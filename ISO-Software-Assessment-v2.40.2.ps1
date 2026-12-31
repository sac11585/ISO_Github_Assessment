# Windows PowerShell 5.1 / Windows Forms. Static discovery only.
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$ErrorActionPreference='Stop'
# Application diagnostics: deliberately omit exception messages, arguments, paths and assessment content.
$script:appDiagPath=$null;$script:appClosing=$false;$script:appFault=$false
try {
 $diagRoot=Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'ISO-Software-Assessment-Diagnostics'
 [void][IO.Directory]::CreateDirectory($diagRoot)
 $script:appDiagPath=Join-Path $diagRoot ('Application-v2.40.2-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+$PID+'-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.log')
}catch{Write-Warning 'Application diagnostic directory unavailable.'}
function Write-AppDiagnostic([string]$event,[string]$detail='') {
 if(!$script:appDiagPath){return}
 try{[IO.File]::AppendAllText($script:appDiagPath,([DateTime]::UtcNow.ToString('o')+' | '+$event+' | '+$detail+[Environment]::NewLine),[Text.Encoding]::UTF8)}catch{}
}
function Write-AppFault([string]$area,$record){
 $script:appFault=$true
 try{ $detail=$area+' | line='+$record.InvocationInfo.ScriptLineNumber;$ex=$record.Exception;for($i=0;$ex -and $i -lt 8;$i++){$detail+=' | exception'+$i+'='+$ex.GetType().FullName+' | hresult='+$ex.HResult;$ex=$ex.InnerException};Write-AppDiagnostic 'ERROR' $detail }catch{}
}
Write-AppDiagnostic 'START' ('PID='+$PID+' | PS='+$PSVersionTable.PSVersion+' | host='+$Host.Name+' | hostVersion='+$Host.Version+' | apartment='+[Threading.Thread]::CurrentThread.GetApartmentState())
try{$p=[Diagnostics.Process]::GetCurrentProcess();try{Write-AppDiagnostic 'PROCESS' ('startedUtc='+$p.StartTime.ToUniversalTime().ToString('o'))}finally{$p.Dispose()}}catch{Write-AppFault 'Process identity' $_}
# Best-effort retention of application logs only. Never delete logs belonging to a live PID.
function Invoke-AppLogRetention {
 if(!$script:appDiagPath){return}
 try {
  $root=Get-Item -LiteralPath (Split-Path -Parent $script:appDiagPath) -Force
  for($ancestor=$root;$ancestor;$ancestor=$ancestor.Parent){if($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint){return}}
  $logs=@(Get-ChildItem -LiteralPath $root.FullName -File -Force | Where-Object {$_.Name -match '^Application-v\d+\.\d+\.\d+-\d{8}-\d{6}-\d+-[a-f0-9]{8}\.log$' -and !($_.Attributes -band [IO.FileAttributes]::ReparsePoint)} | Sort-Object LastWriteTimeUtc)
  $total=0L;foreach($entry in $logs){$total+=$entry.Length}
  $cutoff=[DateTime]::UtcNow.AddDays(-30);$removed=0
  foreach($entry in $logs){
   if($entry.FullName -eq $script:appDiagPath){continue}
   if($entry.LastWriteTimeUtc -ge $cutoff -and $total -le 50MB){continue}
   if($entry.Name -notmatch '-(\d+)-[a-f0-9]{8}\.log$'){continue};$ownerPid=[int]$Matches[1]
   if(Get-Process -Id $ownerPid -ErrorAction SilentlyContinue){continue}
   try {
    $fresh=Get-Item -LiteralPath $entry.FullName -Force
    if($fresh.Attributes -band [IO.FileAttributes]::ReparsePoint){continue}
    if($fresh.LastWriteTimeUtc -ne $entry.LastWriteTimeUtc -or $fresh.Length -ne $entry.Length){continue}
    Remove-Item -LiteralPath $fresh.FullName -ErrorAction Stop
    $total-=$fresh.Length;$removed++
   }catch{Write-AppDiagnostic 'RETENTION' 'A log could not be removed; retained.'}
  }
  Write-AppDiagnostic 'RETENTION' ('removed='+$removed+' | remainingBytes='+$total+' | targetBytes='+50MB)
 }catch{Write-AppDiagnostic 'RETENTION' 'Maintenance unavailable; logs retained.'}
}
Invoke-AppLogRetention
function Open-AppDiagnostic([switch]$Folder){
 try{
  if(!$script:appDiagPath){throw 'Unavailable'}
  $target=if($Folder){Split-Path -Parent $script:appDiagPath}else{$script:appDiagPath}
  if(!(Test-Path -LiteralPath $target)){throw 'Unavailable'}
  if($Folder){Start-Process -FilePath explorer.exe -ArgumentList ('"'+$target+'"')}else{Start-Process -FilePath notepad.exe -ArgumentList ('"'+$target+'"')}
 }catch{[void][Windows.Forms.MessageBox]::Show('Application diagnostic log or folder is unavailable.','Application diagnostics')}
}
# Route unhandled UI exceptions to the enclosing dialog catch rather than silently continuing.
try{[Windows.Forms.Application]::SetUnhandledExceptionMode([Windows.Forms.UnhandledExceptionMode]::ThrowException,$true);Write-AppDiagnostic 'EXCEPTION_MODE' 'Thread exception mode configured'}catch{Write-AppFault 'Exception mode setup' $_;Write-AppDiagnostic 'EXCEPTION_MODE' 'Configuration unavailable; use a fresh PowerShell process'}
function Discover($root) {
 $rows = New-Object 'System.Collections.Generic.List[object]'
 $rules = @(
 @('^requirements.*\.txt$|^setup\.(py|cfg)$','Python / pip','Full SCA'),
 @('^pyproject\.toml$','Python project','Inspect build backend and lock file'),
 @('^poetry\.lock$|^Pipfile\.lock$','Python lock file','Evaluate Quick SCA'),
 @('^Pipfile$','Pipenv','Resolve or inspect lock file'),
 @('^package\.json$','JavaScript / npm ecosystem','Full SCA or supported lock-file Quick SCA'),
 @('^(package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-lock\.yaml)$','JavaScript lock file','Verify Quick SCA support for lock format'),
 @('\.(csproj|fsproj|vbproj)$|^packages\.config$','NuGet','Full SCA or supported artifact/lock scan'),
 @('^packages\.lock\.json$|^project\.assets\.json$','NuGet resolved inventory','Evaluate Quick SCA'),
 @('^pom\.xml$','Maven','Full SCA; compilation only if needed'),
 @('^build\.gradle(\.kts)?$','Gradle','Full SCA'),
 @('^go\.(mod|sum)$','Go modules','Evaluate supported Go collector'),
 @('^Cargo\.(toml|lock)$','Cargo','Verify collector support'),
 @('^composer\.(json|lock)$','Composer','Verify collector support'),
 @('^Gemfile(\.lock)?$','Bundler','Verify collector support'),
 @('^Dockerfile.*$|^Containerfile.*$|^.*compose.*\.ya?ml$','Container configuration','Assess actual container image and OS packages'),
 @('\.(dll|exe|jar|war|so|dylib|whl|nupkg|a|lib|zip|tgz|gz)$','Binary or archive','Artifact SCA where supported; integrity review'),
 @('\.(pt|pth|onnx|safetensors|pkl|gguf)$','Model or serialized artifact','Model provenance, licensing and safe loading review'),
 @('^\.gitmodules$','Git submodule','Review external repository separately'),
 @('\.(ps1|sh|bat|cmd|psd1)$','Script or module','Review downloads, execution and external modules'),
 @('^\.ruby-version$|^\.python-version$|^\.nvmrc$|^\.node-version$|^global\.json$|^\.tool-versions$|^runtime\.txt$','Runtime configuration','Validate required runtime'),
 @('^LICENSE.*$|^COPYING.*$|^NOTICE.*$','License evidence','Review license obligations')
 )
 $runtime=New-Object 'System.Collections.Generic.List[object]'; $commands=New-Object 'System.Collections.Generic.List[object]'; $licenses=New-Object 'System.Collections.Generic.List[object]'; $langs=@{}; $stack=New-Object 'System.Collections.Generic.Stack[string]'; $stack.Push($root); $count=0; $warnings=@()
 while($stack.Count -gt 0){
  $dir=$stack.Pop()
  try {$items=Get-ChildItem -LiteralPath $dir -Force -ErrorAction Stop} catch {$warnings += "Unreadable directory (possible path length or access limitation): $dir"; continue}
  foreach($f in $items){
   if($f.Attributes -band [IO.FileAttributes]::ReparsePoint){$warnings += "Skipped link: $($f.FullName)";continue}
   if($f.PSIsContainer){if($f.Name -ne '.git'){$stack.Push($f.FullName)};continue}
   $count++; $rel=$f.FullName.Substring($root.Length).TrimStart([char[]]@('\','/'))
   $ext=$f.Extension.ToLowerInvariant(); if($ext -in @('.py','.js','.jsx','.ts','.tsx','.cs','.java','.kt','.go','.rs','.php','.rb','.ps1','.sh','.c','.cpp','.h','.swift','.vb')){if(!$langs.ContainsKey($ext)){$langs[$ext]=0};$langs[$ext]++}
   if($count % 100 -eq 0){$progressState.Stage="Identifying dependency files: $count files inspected..."}
   # Read-only version evidence from selected configuration files.
   if($f.Length -le 1048576 -and ($f.Name -in @('maven-wrapper.properties','gradle-wrapper.properties','.tool-versions','rust-toolchain.toml') -or $rel -match '^\.github[\\/]workflows[\\/].+\.ya?ml$')){
    try{
     $vc=Get-Content -LiteralPath $f.FullName -Raw -ErrorAction Stop
     $patterns=@()
     switch($f.Name){
      'maven-wrapper.properties' {$patterns+=,@('Maven','apache-maven-(\d+\.\d+\.\d+)-bin','Version specified in build settings')}
      'gradle-wrapper.properties' {$patterns+=,@('Gradle','gradle-(\d+(?:\.\d+){1,2})-(?:bin|all)','Version specified in build settings')}
      '.tool-versions' {foreach($pair in @(@('java','Java JDK'),@('python','Python'),@('nodejs','Node.js'),@('maven','Maven'),@('gradle','Gradle'),@('ruby','Ruby'),@('golang','Go'),@('php','PHP'))){$patterns+=,@($pair[1],('(?m)^'+$pair[0]+'\s+(\d+(?:\.\d+){0,2})\s*$'),'Tool version configuration')}}
      'rust-toolchain.toml' {$patterns+=,@('Cargo','(?m)^\s*channel\s*=\s*["''](\d+\.\d+\.\d+)["'']','Rust toolchain configuration')}
      default {foreach($pair in @(@('java-version','Java JDK'),@('python-version','Python'),@('node-version','Node.js'),@('dotnet-version','.NET SDK'),@('go-version','Go'),@('ruby-version','Ruby'))){$patterns+=,@($pair[1],('(?m)^\s*'+$pair[0]+'\s*:\s*["'']?(\d+(?:\.\d+){0,2})["'']?\s*(?:#.*)?$'),'CI version observed; not a mandatory requirement')}}
     }
     foreach($pat in $patterns){foreach($vm in [regex]::Matches([string]$vc,$pat[1])){$runtime.Add([pscustomobject]@{Runtime=$pat[0];Version=$vm.Groups[1].Value;Basis=$pat[2];Path=$rel;Line=''})}}
    }catch{$warnings += "Version evidence unreadable: $rel"}
   }
   $interesting=$f.Name -match '^(Dockerfile|Containerfile|package\.json$|pyproject\.toml$|setup\.(py|cfg)$|\.python-version$|\.nvmrc$|\.node-version$|global\.json$|\.tool-versions$|runtime\.txt$|LICENSE|COPYING|NOTICE|pom\.xml$|build\.gradle|.*compose.*\.ya?ml$)' -or $ext -in @('.ps1','.sh','.cmd','.bat','.psd1','.csproj','.fsproj','.vbproj')
   if($interesting){
    if($f.Length -gt 1048576){$warnings += "Content inspection skipped (over 1 MiB): $rel"}
    else{try{
     $content=Get-Content -LiteralPath $f.FullName -Raw -ErrorAction Stop
     if($null -eq $content){$content=''}
     $lineNo=0
     foreach($line in ($content -split '\r?\n')){
      $lineNo++
      if($line -match '^\s*FROM\s+(?:--platform=\S+\s+)?(?:[\w.-]+/)*(python|node|openjdk|eclipse-temurin|golang|rust|mcr\.microsoft\.com/dotnet/sdk):([^\s@]+)'){
       $runtime.Add([pscustomobject]@{Runtime=$Matches[1];Version=$Matches[2];Basis='Container image tag (inferred)';Path=$rel;Line=$lineNo})
      }
      if($line -match '^\s*(requires-python|python_requires|python)\s*=\s*["'']([^"'']+)'){
       $runtime.Add([pscustomobject]@{Runtime='Python';Version=$Matches[2];Basis='Declared setting; verify scope';Path=$rel;Line=$lineNo})
      }
      if($line -match '<TargetFrameworks?>([^<]+)' -or $line -match '<java.version>([^<]+)'){
       $runtime.Add([pscustomobject]@{Runtime='Build target';Version=$Matches[1];Basis='Declared project target';Path=$rel;Line=$lineNo})
      }
      if($line -match '(?i)\b(pip3?\s+install|npm\s+(?:ci|install)|yarn\s+install|pnpm\s+install|apt(?:-get)?\s+install|apk\s+add|dnf\s+install|yum\s+install|curl|wget|Invoke-WebRequest|Invoke-RestMethod|Install-Module|dotnet\s+restore|git\s+clone)\b'){
       $commands.Add([pscustomobject]@{Path=$rel;Line=$lineNo;Indicator=$Matches[1];Review='Inspect command and continuation lines; verify provenance and scan coverage'})
      }
     }
     if($f.Name -eq 'package.json'){try{$j=ConvertFrom-Json -InputObject $content;foreach($key in @('node','npm','yarn','pnpm')){if($j.engines -and $j.engines.$key){$runtime.Add([pscustomobject]@{Runtime=$key;Version=[string]$j.engines.$key;Basis='Declared engines requirement';Path=$rel;Line=''})}}}catch{$warnings += "Invalid package.json: $rel"}}
     if($f.Name -in @('.python-version','.nvmrc','.node-version','runtime.txt','.tool-versions','global.json')){$runtime.Add([pscustomobject]@{Runtime=$f.Name;Version=($content.Trim() | Select-Object -First 1);Basis='Runtime configuration; verify scope';Path=$rel;Line=''})}
     if($f.Name -match '^(LICENSE|COPYING|NOTICE)'){
      $id='Unknown / manual review';$flag='Confirm scope and obligations'
      if($content -match '(?i)Attribution.NonCommercial.ShareAlike|CC BY-NC-SA|creativecommons.org/licenses/by-nc-sa'){$id='Possible CC BY-NC-SA';$flag='Review noncommercial and share-alike terms'}
      elseif($content -match 'GNU AFFERO GENERAL PUBLIC LICENSE'){$id='Possible AGPL';$flag='Review network copyleft obligations'}
      elseif($content -match 'GNU GENERAL PUBLIC LICENSE'){$id='Possible GPL';$flag='Review copyleft obligations'}
      elseif($content -match 'Apache License\s+Version 2\.0'){$id='Possible Apache-2.0'}
      elseif($content -match 'Permission is hereby granted, free of charge'){$id='Possible MIT'}
      $licenses.Add([pscustomobject]@{Path=$rel;Candidate=$id;Review=$flag})
     }
    }catch{$warnings += "Content inspection failed: $rel"}}
   }
   foreach($r in $rules){if($f.Name -match $r[0]){
    $hint=''; if($f.Length -le 262144 -and ($r[1] -in @('Container configuration','Runtime configuration','Python project','JavaScript / npm ecosystem','NuGet','Maven','Gradle'))){
     try {$lines=Get-Content -LiteralPath $f.FullName -TotalCount 500; $hint=($lines | Where-Object {$_ -match '^\s*FROM\s|requires-python|python_requires|TargetFramework|"engines"|"node"\s*:|java.version|sourceCompatibility|"sdk"|^\s*python\s*='} | Select-Object -First 8) -join ' | '; if($r[1] -eq 'Runtime configuration'){$hint=($lines|Select-Object -First 8)-join ' | '}}catch{$warnings += "Cannot read: $rel"}
    }
    $rows.Add([pscustomobject]@{Path=$rel;Category=$r[1];Recommendation=$r[2];Evidence=$hint})
   }}
   if($rel -match '(^|[\\/])(vendor|third.party|node_modules|site-packages|external|libs)([\\/]|$)'){$rows.Add([pscustomobject]@{Path=$rel;Category='Potential bundled dependency';Recommendation='Review provenance and unmanaged components';Evidence=''})}
  }
 }
 [pscustomobject]@{Rows=$rows;Runtimes=$runtime;Commands=$commands;Licenses=$licenses;Languages=(($langs.GetEnumerator()|Sort-Object Name|ForEach-Object {"$($_.Name): $($_.Value)"}) -join ', ');Count=$count;Warnings=$warnings}
}
function Get-Plan($r){
 if($r.IsSbom){[pscustomobject]@{Activity='Supplied SBOM inventory';Recommendation='Review Veracode results and reconcile against intended deployment';EvidenceCount=$r.Count;Status='Coverage unverified'};return}
 $spec=@(
 @('Python dependencies','Python / pip|Python project|Python lock file|Pipenv','Full SCA for pip; verify other collector and lock support'),
 @('JavaScript dependencies','JavaScript','Full SCA or supported lock-file Quick Scan'),
 @('.NET dependencies','NuGet','Full SCA or supported resolved inventory scan'),
 @('Java dependencies','Maven|Gradle','Full SCA; verify build requirements'),
 @('Other managed dependencies','Go modules|Cargo|Composer|Bundler','Verify supported collector and resolution requirements'),
 @('Container security','Container configuration','Assess actual deployed image, OS packages and configuration'),
 @('Bundled components','Potential bundled dependency|Git submodule','Identify upstream versions, provenance, licenses and additional SCA coverage'),
 @('Source and scripts','Script or module','SAST where supported and targeted manual review'),
 @('Binary artifacts','Binary or archive','Artifact SCA where supported; verify integrity'),
 @('Model artifacts','Model or serialized artifact','Review model provenance, license and safe loading'),
 @('Licensing','License evidence','SCA license analysis and manual scope review'))
 foreach($s in $spec){$hits=@($r.Rows|Where-Object {$_.Category -match $s[1]});if($hits.Count){[pscustomobject]@{Activity=$s[0];Recommendation=$s[2];EvidenceCount=$hits.Count;Status='Not performed'}}}
 if($r.Commands.Count){[pscustomobject]@{Activity='External installation and downloads';Recommendation='Review commands and continuation lines; include dependencies outside manifests';EvidenceCount=$r.Commands.Count;Status='Not performed'}}
 if($r.Languages -and -not @($r.Rows|Where-Object Category -eq 'Script or module').Count){[pscustomobject]@{Activity='Source code';Recommendation='SAST where supported and manual review';EvidenceCount='See overview';Status='Not performed'}}
}
function Get-Bundles($r){
 $r.Rows|Where-Object Category -eq 'Potential bundled dependency'|ForEach-Object {
  $parts=$_.Path -split '[\\/]';$i=0;while($i -lt $parts.Count -and $parts[$i] -notmatch '^(vendor|third.party|node_modules|site-packages|external|libs)$'){$i++}
  $end=[Math]::Min($i+1,$parts.Count-2);if($end -lt $i){$end=$i};if($end -ge 0 -and $end -lt $parts.Count){($parts[0..$end] -join '\')}
 }|Group-Object|ForEach-Object {[pscustomobject]@{Candidate=$_.Name;EvidenceCount=$_.Count;Confidence='Directory heuristic; verify identity and version'}}
}
$form=New-Object Windows.Forms.Form;$form.Text='ISO Third-Party Software Assessment | v2.40.2';$form.Size=New-Object Drawing.Size(1200,800);$form.StartPosition='CenterScreen';$wa=[Windows.Forms.Screen]::FromPoint([Windows.Forms.Cursor]::Position).WorkingArea;$form.MinimumSize=New-Object Drawing.Size(([Math]::Min(850,$wa.Width)),([Math]::Min(600,$wa.Height)));$form.StartPosition='Manual';$form.Size=New-Object Drawing.Size(([Math]::Min(1400,$wa.Width)),([Math]::Min(900,$wa.Height)));$form.Location=New-Object Drawing.Point(($wa.X+[int](($wa.Width-$form.Width)/2)),($wa.Y+[int](($wa.Height-$form.Height)/2)));$form.Font=New-Object Drawing.Font('Segoe UI',11,[Drawing.FontStyle]::Regular);$form.AutoScaleMode='Dpi'
$panel=New-Object Windows.Forms.TableLayoutPanel;$panel.Dock='Fill';$panel.ColumnCount=1;$panel.AutoSize=$false;[void]$panel.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Percent,100)));$panel.RowCount=7;$form.Controls.Add($panel)
foreach($h in @(26,32,26,32,44,34)){[void]$panel.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::Absolute,$h)))};[void]$panel.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::Percent,100)))
function LabelAt($text,$row){$l=New-Object Windows.Forms.Label;$l.Text=$text;$l.Dock='Fill';$panel.Controls.Add($l,0,$row)}
LabelAt 'GitHub repository URL (HTTPS)' 0
$source=New-Object Windows.Forms.TextBox;$source.Dock='Fill';$panel.Controls.Add($source,0,1)
LabelAt 'Optional branch, tag or commit' 2
$ref=New-Object Windows.Forms.TextBox;$ref.Dock='Fill';$panel.Controls.Add($ref,0,3)
$bar=New-Object Windows.Forms.FlowLayoutPanel;$bar.Dock='Fill';$bar.AutoSize=$true;$bar.AutoSizeMode='GrowAndShrink';$panel.RowStyles[4].SizeType='AutoSize';$panel.Controls.Add($bar,0,4)
function Btn($label){$b=New-Object Windows.Forms.Button;$b.Text=$label;$b.AutoSize=$true;$bar.Controls.Add($b);$b}
$run=Btn 'Discover repository';$save=Btn 'Export HTML';$save.Enabled=$false
$cleanup=Btn 'Complete Assessment Cleanup'
$script:ownedRoots=New-Object 'System.Collections.Generic.List[string]'
$script:exported=$false
$status=New-Object Windows.Forms.Label;$status.Dock='Fill';$status.Text='Ready to discover repository.';$discoveryBar=New-Object Windows.Forms.FlowLayoutPanel;$discoveryBar.Dock='Fill';$discoveryBar.WrapContents=$false
$discoverySpinner=New-Object Windows.Forms.Panel;$discoverySpinner.Size=New-Object Drawing.Size(26,26);$discoverySpinner.Visible=$false
$discoveryProgress=New-Object Windows.Forms.Panel;$discoveryProgress.Size=New-Object Drawing.Size(100,18);$discoveryProgress.Visible=$false
$status.AutoSize=$true;$status.Dock='None';$discoveryBar.Controls.Add($discoverySpinner);$discoveryBar.Controls.Add($discoveryProgress);$discoveryBar.Controls.Add($status);$panel.Controls.Add($discoveryBar,0,5)
$tabs=New-Object Windows.Forms.TabControl;$tabs.Dock='Fill';$panel.Controls.Add($tabs,0,6)
$views=@{};$grids=@{}
foreach($name in @('Overview','Assessment plan','Runtimes','Bundled components','Install indicators','Licenses','Evidence','Warnings')){
 $page=New-Object Windows.Forms.TabPage;$page.Text=$name;$tabs.TabPages.Add($page)
 if($name -in @('Overview','Warnings')){$t=New-Object Windows.Forms.TextBox;$t.Multiline=$true;$t.ReadOnly=$true;$t.ScrollBars='Both';$t.Dock='Fill';$page.Controls.Add($t);$views[$name]=$t}
 else{$g=New-Object Windows.Forms.DataGridView;$g.ShowCellToolTips=$false;$g.Dock='Fill';$g.ReadOnly=$true;$g.AllowUserToAddRows=$false;$g.AutoSizeColumnsMode='Fill';$g.DefaultCellStyle.WrapMode='True';$g.AutoSizeRowsMode='AllCells';$page.Controls.Add($g);$grids[$name]=$g
 if($name -eq 'Evidence'){$search=New-Object Windows.Forms.TextBox;$search.Dock='Top';$page.Controls.Add($search);$search.BringToFront();$search.Add_TextChanged({if($script:result){$q=$search.Text;Set-Grid 'Evidence' @($script:result.Rows|Where-Object {($_.Path+' '+$_.Category+' '+$_.Recommendation+' '+$_.Evidence).IndexOf($q,[StringComparison]::OrdinalIgnoreCase) -ge 0})}})}}
}
function Set-Grid($name,$data){$g=$grids[$name];$g.DataSource=$null;$list=New-Object System.Collections.ArrayList;foreach($item in $data){[void]$list.Add($item)};if($list.Count){$g.DataSource=$list;if($name -eq 'SBOM Components'){foreach($column in $g.Columns){if($column.DataPropertyName -in @('Returned','InputLicense','ReturnedLicense','PackageEcosystem')){$column.Visible=$false}}}}}
$run.Add_Click({
 if($script:scanProcess -or $script:busyOperation){return}
 if($scanChoice.SelectedIndex -in @(2,3)){Import-AssessmentSbom;return}
 if($script:ownedRoots.Count){$pendingSource=$source.Text;$pendingRef=$ref.Text;if(!(Invoke-AssessmentCleanup)){return};$source.Text=$pendingSource;$ref.Text=$pendingRef}
 $script:exported=$false;$script:sbom=$null
 Select-ScanWorkflowTab
 $oldPrompt=$env:GIT_TERMINAL_PROMPT
 Start-DiscoveryActivity 'Validating repository source...'
 try{
 Reset-ScanPresentation;Reset-Readiness;$script:logFolder=$null;$scopeBox.Items.Clear();[void]$scopeBox.Items.Add('Automatic repository discovery');$scopeBox.SelectedIndex=0;$scopeBox.Enabled=$false;$script:scanRoot=$null;$script:scanRecords=@();$script:reportUrl='';$openReport.Enabled=$false;$resultStatus.Text='No scan results yet.';$resultBrief.Clear();$scanOutput.Clear();$envOutput.Clear();$run.Enabled=$false;$save.Enabled=$false;$script:result=$null;$script:sections=[ordered]@{};foreach($g in $grids.Values){$g.DataSource=$null};foreach($v in $views.Values){$v.Clear()};$status.Text='Discovering...';$form.Refresh()
  $inputPath=$source.Text.Trim();$revision=$ref.Text.Trim()
  $payload=Invoke-DiscoveryWorker $inputPath $revision
  $root=$payload.Root;$commit=$payload.Commit;$script:assessmentInput=$inputPath;$script:assessmentRevision=$revision;$script:assessmentCommit=$commit;$script:scanRoot=$root;$script:result=$payload.Result
  foreach($path in @($result.Rows | Where-Object {$_.Category -eq 'Python / pip' -and $_.Path -match '(^|[\\/])requirements[^\\/]*\.txt$'} | Select-Object -ExpandProperty Path -Unique | Sort-Object)){[void]$scopeBox.Items.Add($path)}
  $scopeBox.Enabled=($scanChoice.SelectedIndex -eq 1 -and $scopeBox.Items.Count -gt 1)
  $script:sections=[ordered]@{'Assessment plan'=@(Get-Plan $result);'Runtimes'=@($result.Runtimes.ToArray());'Bundled components'=@(Get-Bundles $result);'Install indicators'=@($result.Commands.ToArray());'Licenses'=@($result.Licenses.ToArray());'Evidence'=@($result.Rows.ToArray())}
  $trace='Git HEAD identified; working files may differ from commit'
  $script:summary="Source: $inputPath`r`nWorkspace: $root`r`nTraceability: $trace`r`nCommit: $commit`r`nFiles inspected: $($result.Count)`r`nEvidence records: $($result.Rows.Count)`r`nLanguage extensions: $($result.Languages)`r`nAssessment activities: $($sections['Assessment plan'].Count)`r`n`r`nDiscovery only. No vulnerability or license compliance determination. Verify collector support and deployment scope. Detailed evidence is available in exported reports."
  $script:warningText=(@('Static heuristics can miss dependencies, multiline commands and runtime requirements.','No project code executed by discovery; Git may invoke configured filters or credential helpers. Use an isolated VM.','Temporary assessment workspaces are retained until analyst-initiated cleanup. Exported reports and diagnostic logs are preserved.','No evidence does not establish absence of dependencies.')+@($result.Warnings)) -join "`r`n"
  $views['Overview'].Text=$summary;$views['Warnings'].Text=$warningText;$search.Clear();foreach($key in $sections.Keys){if($grids.ContainsKey($key)){Set-Grid $key $sections[$key]}};$save.Enabled=$true;$startScan.Enabled=$true;Update-ScanMethod -Assess
 }catch{$script:result=$null;$script:scanRoot=$null;$readyButton.Enabled=$false;$readyNote.Text='Discovery failed; readiness not assessed.';$status.Text='Discovery failed';$views['Warnings'].Text=$_.Exception.Message;Select-ScanWorkflowTab;$actionText.Text='Discovery failed: '+$_.Exception.Message;$scanStatus.Text='Discovery failed: '+$_.Exception.Message}finally{$env:GIT_TERMINAL_PROMPT=$oldPrompt;Stop-DiscoveryActivity}
})
# Report-only helpers: encode all text and link only complete HTTPS URL fields.
# CVE research links are constructed locally; never navigate to a supplied URL here.
$script:cvePattern='(?i)(?<![A-Za-z0-9_-])CVE-[0-9]{4}-[0-9]{4,}(?![A-Za-z0-9_-])'
function Get-AssessmentCveIds([string]$value){
 foreach($m in [regex]::Matches($value,$script:cvePattern)){ $m.Value.ToUpperInvariant() }
}
function Convert-CveReportText([string]$value){
 $b=New-Object System.Text.StringBuilder;$offset=0
 foreach($m in [regex]::Matches($value,$script:cvePattern)){
  [void]$b.Append([Net.WebUtility]::HtmlEncode($value.Substring($offset,$m.Index-$offset)))
  $id=$m.Value.ToUpperInvariant()
  [void]$b.Append('<a href="https://nvd.nist.gov/vuln/detail/'+$id+'" target="_blank" rel="noopener noreferrer">'+[Net.WebUtility]::HtmlEncode($m.Value)+'</a>')
  $offset=$m.Index+$m.Length
 }
 [void]$b.Append([Net.WebUtility]::HtmlEncode($value.Substring($offset)));return $b.ToString()
}
function Convert-AssessmentReportTable($Rows,[switch]$CveLinks) {
 $items=@($Rows | Where-Object { $null -ne $_ })
 if(!$items.Count){return '<p>No records available; not proof of absence.</p>'}
 $columns=@($items[0].PSObject.Properties.Name)
 $b=New-Object System.Text.StringBuilder
 [void]$b.Append('<div class="table-wrap" tabindex="0"><table><thead><tr>')
 foreach($name in $columns){[void]$b.Append('<th scope="col">'+[Net.WebUtility]::HtmlEncode($name)+'</th>')}
 [void]$b.Append('</tr></thead><tbody>')
 foreach($item in $items){
  [void]$b.Append('<tr>')
  foreach($name in $columns){
   $value=[string]$item.$name;$encoded=[Net.WebUtility]::HtmlEncode($value);$uri=$null
   if($value -match '^https://[^\s]+$' -and [Uri]::TryCreate($value,[UriKind]::Absolute,[ref]$uri) -and $uri.Scheme -eq 'https' -and !$uri.UserInfo -and $uri.Host){$encoded='<a href="'+$encoded+'" target="_blank" rel="noopener noreferrer">'+$encoded+'</a>'}
   if($CveLinks -and $name -in @('CVE','Description') -and @(Get-AssessmentCveIds $value).Count){$encoded=Convert-CveReportText $value}
   [void]$b.Append('<td>'+$encoded+'</td>')
  }
  [void]$b.Append('</tr>')
 }
 [void]$b.Append('</tbody></table></div>');return $b.ToString()
}
function Get-AssessmentExecutiveSummary {
 $latest=$script:scanRecords|Select-Object -Last 1
 $readiness=$script:sections['Readiness summary']|Select-Object -First 1
 $rows=[ordered]@{
  'Latest scan method'= $(if($latest){$latest.Method}else{'Not performed'})
  'Latest scan status'= $(if($latest){$latest.Status}else{'Not performed'})
  'Readiness'= $(if($readiness){$readiness.OverallStatus}else{'Not assessed'})
 }
 foreach($metric in @('Total Libraries','Vulnerable Libraries','Critical Risk Vulnerabilities','High Risk Vulnerabilities','Medium Risk Vulnerabilities','Low Risk Vulnerabilities','Unique Library Licenses','Unique Libraries With High Risk License','Unique Libraries With Medium Risk License','Unique Libraries With Low Risk License','Package Manager(s)')){
  $m=$script:sections['SCA summary']|Where-Object Metric -eq $metric|Select-Object -First 1
  $rows[$metric]=$(if($m){$m.Value}else{'Not available'})
 }
 if($script:sbom){foreach($metric in @('Submitted inventory entries','Returned inventory entries')){$m=$script:sections['SCA summary']|Where-Object Metric -eq $metric|Select-Object -First 1;$rows[$metric]=if($m){$m.Value}else{'Not available'}}}
 $rows['Reported collector']=$rows['Package Manager(s)'];$rows.Remove('Package Manager(s)')
 $rows['Dependency coverage']='Unverified; review inventory and collector evidence';if($script:sbom){$rows['Dependency coverage']=if($latest.Method -eq 'SBOM SCA (Quick Scan)'){'Unverified; aggregate identified library count does not establish component-level matching'}else{'Unverified; returned inventory is not confirmed matching coverage'}}
 $rows['Collector evidence']=$(($script:sections['SCA collectors']|Where-Object {$_}|ForEach-Object {$_.Collector+': '+$_.Status}) -join '; ')
 foreach($key in $rows.Keys){$v=$rows[$key];if($null -eq $v -or [string]$v -eq ''){$v='Not available'};[pscustomobject]@{Measure=$key;Result=$v}}
}
function Convert-ExecutiveCards {
 $all=@(Get-AssessmentExecutiveSummary);$b=New-Object System.Text.StringBuilder
 $groups=[ordered]@{'Assessment status'=@('Latest scan method','Latest scan status','Readiness');'Software composition analysis'=@('Total Libraries','Vulnerable Libraries','Critical Risk Vulnerabilities','High Risk Vulnerabilities','Medium Risk Vulnerabilities','Low Risk Vulnerabilities');'License risk classification'=@('Unique Library Licenses','Unique Libraries With High Risk License','Unique Libraries With Medium Risk License','Unique Libraries With Low Risk License');'Coverage and limitations'=@('Reported collector','Collector evidence','Dependency coverage')}
 if($script:sbom){$latest=$script:scanRecords|Select-Object -Last 1;if($latest.Method -eq 'SBOM SCA (Quick Scan)'){$groups['Software composition analysis']=@('Submitted inventory entries')+@($groups['Software composition analysis'])}else{$groups['Software composition analysis']=@('Submitted inventory entries','Returned inventory entries')+@($groups['Software composition analysis']|Where-Object {$_ -ne 'Total Libraries'})}}
 foreach($group in $groups.Keys){[void]$b.Append('<h3>'+[Net.WebUtility]::HtmlEncode($group)+'</h3><div class="metrics">');foreach($key in $groups[$group]){$r=$all|Where-Object Measure -eq $key|Select-Object -First 1;$class='metric';if($key -match 'Critical Risk|High Risk'){$class+=' high'}elseif($key -match 'Medium Risk'){$class+=' medium'};[void]$b.Append('<div class="'+$class+'"><span>'+[Net.WebUtility]::HtmlEncode($key)+'</span><strong>'+[Net.WebUtility]::HtmlEncode([string]$r.Result)+'</strong></div>')};[void]$b.Append('</div>')};return $b.ToString()
}
function Get-ReportIdentity {
 $latest=$script:scanRecords|Select-Object -Last 1
 $requested=if($script:assessmentRevision){$script:assessmentRevision}elseif($script:assessmentInput -match '^https://'){'Default branch'}else{'Not applicable (local source or SBOM)'}
 $identity=[ordered]@{'Repository / source'=$script:assessmentInput;'Requested revision'=$requested;'Resolved commit'=$script:assessmentCommit;'Report generated (local)'=(Get-Date -Format o);'Latest scan time'=$(if($latest){$latest.Time}else{'Not performed'});'Utility version'='v2.40.2';'SCA method'=$(if($latest){$latest.Method}else{'Not performed'});'Requested npm/Yarn scope'=$(if($latest){$latest.RequestedNpmYarnScope}else{'Not performed'});'Scope policy'=$(if($latest){$latest.ScopePolicy}else{'Not performed'});'Requested generic scope'=$(if($latest){$latest.RequestedGenericScope}else{'Not performed'});'Scope limitations'=$(if($latest){$latest.ScopeNote}else{'Not performed'});'Reported collector'=$(($script:sections['SCA summary']|Where-Object Metric -eq 'Package Manager(s)'|Select-Object -First 1).Value)}
 if($latest -and $latest.Method -ne 'SBOM SCA (REST API)'){$identity['SCA agent reference']=$latest.AgentVersionReference;$identity['Detected SCA agent']=$latest.DetectedAgentVersion;$identity['Agent version decision']=$latest.AgentVersionDecision;$identity['Agent version acknowledgement']=$latest.AgentVersionAcknowledgedAt;$identity['Reported scan engine version']=$latest.ReportedAgentVersion;$identity['Reported engine verification']=$latest.AgentReportVerification}else{$identity['SCA agent version check']=if($latest){'Not applicable - REST API'}else{'Not performed'}}
 foreach($key in $identity.Keys){$v=[string]$identity[$key];if(!$v){$v='Not available'};[pscustomobject]@{Measure=$key;Result=$v}}
}
# Report-only projections; retain original evidence in expandable sections.
function Convert-FriendlyReportSection($name,$data){
 $friendly=@(switch($name){
  'Scan readiness' {foreach($r in $data){[pscustomobject][ordered]@{'Software'=$r.Tool;'Version guidance'=$r.RecommendedVersion;'Version evidence'=$r.VersionEvidence;'Installed software'=$r.DisplayInstalled;'Installation guidance'=$r.Necessity;'Official download'=$r.OfficialDownload;'Recommended action'=$r.ScopeAction;'Assessment impact'=$r.CoverageImpact}}}
  'Collection options' {foreach($r in $data){[pscustomobject][ordered]@{'Software package type'=$r.Collector;'Full SCA'=$r.FullSCA;'Quick SCA'=$r.QuickSCA;'Checks for use of vulnerable functions'=$r.VulnerableMethods;'Dependency files found'=$r.LockEvidence;'Veracode documentation'=$r.Source}}}
  'Readiness summary' {foreach($r in $data){[pscustomobject][ordered]@{'Readiness status'=$r.OverallStatus;'Quick SCA alternative'=$r.QuickReadiness;'Next steps'=$r.Proceed;'Installation guidance'=$r.Installation;'Assessment limitations'=$r.Limitations}}}
 })
 if($name -eq 'SBOM Components'){
  $latest=$script:scanRecords|Select-Object -Last 1
  $notice=if($latest.Method -eq 'SBOM SCA (Quick Scan)'){'Declared inventory only; no component-level matching is inferred. License metadata is supplied by the SBOM. Agent-reported aggregate license risk is shown separately where available.'}else{'License information is metadata only. Veracode SBOM REST API does not provide a license risk classification.'}
  return ('<p class="notice">'+[Net.WebUtility]::HtmlEncode($notice)+'</p>')+(Convert-AssessmentReportTable $data)
 }
 if(!$friendly.Count){return (Convert-AssessmentReportTable $data -CveLinks:($name -eq 'SCA vulnerabilities'))}
 return (Convert-AssessmentReportTable $friendly)+'<details><summary>Technical details (for support staff)</summary>'+(Convert-AssessmentReportTable $data)+'</details>'
}
function Get-ReportAnchor([string]$name){return 'section-'+($name.ToLowerInvariant() -replace '[^a-z0-9]+','-').Trim('-')}
function Get-ReportHeading([string]$name){return '<h2 id="'+(Get-ReportAnchor $name)+'">'+[Net.WebUtility]::HtmlEncode($name)+'</h2>'}
function Get-ReportContents {
 $names=@('Executive assessment summary','Repository discovery context')+@($script:sections.Keys);if($script:scanRecords.Count){$names+= 'Scan execution records (coverage unverified)'};$names+='Warnings and limitations'
 $links=foreach($name in $names){'<li><a href="#'+(Get-ReportAnchor $name)+'">'+[Net.WebUtility]::HtmlEncode($name)+'</a></li>'};return '<nav aria-label="Table of contents"><h2>Contents</h2><ul>'+($links -join '')+'</ul></nav>'
}
$save.Add_Click({$d=New-Object Windows.Forms.FolderBrowserDialog;try{if($d.ShowDialog() -ne 'OK'){return};foreach($owned in $script:ownedRoots){$dest=[IO.Path]::GetFullPath($d.SelectedPath).TrimEnd('\');if($dest -eq $owned -or $dest.StartsWith($owned+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Export outside the temporary repository.'}};$base=Join-Path $d.SelectedPath ('ISO-Assessment-v2.40.2-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString().Substring(0,8));$html="<!doctype html><html><head><meta charset='utf-8'><title>ISO Third-Party Software Assessment Report v2.40.2</title><style>body{font:15px Arial,sans-serif;margin:32px;color:#183047;line-height:1.45}h1{font-size:28px}h2{margin-top:32px;border-bottom:2px solid #ccd5df;padding-bottom:6px}.table-wrap{overflow-x:auto;max-width:100%;margin-bottom:18px}table{border-collapse:collapse;width:100%}td,th{border:1px solid #ccd5df;padding:9px;text-align:left;vertical-align:top;min-width:110px;max-width:420px;overflow-wrap:anywhere;white-space:pre-wrap}th{background:#e6edf5}tbody tr:nth-child(even){background:#f5f8fb}a{color:#075a9c;text-decoration:underline}pre{white-space:pre-wrap;overflow-wrap:anywhere}.notice{border-left:4px solid #64748b;padding:12px;background:#f5f8fb}.metrics{display:grid;grid-template-columns:repeat(auto-fit,minmax(190px,1fr));gap:12px;margin-bottom:20px}.metric{border:1px solid #ccd5df;border-radius:6px;padding:14px;background:#f5f8fb;overflow-wrap:anywhere}.metric span{display:block;font-size:13px}.metric strong{display:block;font-size:18px;margin-top:5px}.metric.high strong{color:#9b2226}.metric.medium strong{color:#805500}nav ul{columns:2;padding-left:24px}h3{margin-top:24px}@media(max-width:650px){nav ul{columns:1}}</style></head><body><h1>ISO Third-Party Software Assessment Report v2.40.2</h1>$(Convert-AssessmentReportTable @(Get-ReportIdentity))$(Get-ReportContents)$(Get-ReportHeading 'Executive assessment summary')<p class='notice'>Assessment evidence only. Scan completion does not establish security approval, complete coverage or license compliance. Review the selected revision, collector evidence and limitations.</p>$(Convert-ExecutiveCards)$(Get-ReportHeading 'Repository discovery context')<pre>$([Net.WebUtility]::HtmlEncode($summary))</pre>"
 $latestReportScan=$script:scanRecords|Select-Object -Last 1
 foreach($key in $sections.Keys){$data=$sections[$key];$html+=(Get-ReportHeading $key);if($data.Count){$html+=(Convert-FriendlyReportSection $key $data)}elseif($key -in @('SCA summary','SCA vulnerabilities','SCA outdated libraries','SCA collectors') -and (!$latestReportScan -or $latestReportScan.ExitCode -ne 0 -or $latestReportScan.Status -notmatch '^Completed')){$html+='<p>Assessment incomplete - results unavailable.</p>'}else{$html+='<p>No indicators detected; not proof of absence.</p>'}}
 if($script:scanRecords.Count){$html+=(Get-ReportHeading 'Scan execution records (coverage unverified)'); $html+=(Convert-AssessmentReportTable $script:scanRecords)}
 $html+="$(Get-ReportHeading 'Warnings and limitations')<pre>$([Net.WebUtility]::HtmlEncode($warningText))</pre></body></html>";Set-Content -LiteralPath "$base.html" -Value $html -Encoding UTF8 -ErrorAction Stop;$script:exported=$true;[Windows.Forms.MessageBox]::Show("Saved HTML report: $base.html")|Out-Null
 }catch{[Windows.Forms.MessageBox]::Show($_.Exception.Message)|Out-Null}finally{$d.Dispose()}})

# Version 2 pilot: use the installed agent, not repository-provided executables.
$script:scanRecords=@();$script:scanRoot=$null;$script:scanProcess=$null
$envPage=New-Object Windows.Forms.TabPage;$envPage.Text='Environment';$tabs.TabPages.Add($envPage)
$envOutput=New-Object Windows.Forms.TextBox;$envOutput.Multiline=$true;$envOutput.ReadOnly=$true;$envOutput.ScrollBars='Both';$envOutput.Dock='Fill';$envPage.Controls.Add($envOutput)
$check=New-Object Windows.Forms.Button;$check.Text='Check installed tools';$check.Dock='Top';$check.Height=40;$envPage.Controls.Add($check);$check.BringToFront()
function Find-Installed($name){
 # Search PATH only, reject relative entries and repository-local executables.
 foreach($dir in ($env:Path -split ';')){if(!$dir -or ![IO.Path]::IsPathRooted($dir)){continue};try{$candidate=Join-Path $dir.Trim('"') $name;if(Test-Path -LiteralPath $candidate -PathType Leaf){$full=[IO.Path]::GetFullPath($candidate);if($script:scanRoot -and $full.StartsWith($script:scanRoot+'\',[StringComparison]::OrdinalIgnoreCase)){continue};return $full}}catch{}}
}
$check.Add_Click({
 $lines=@('PATH and session inventory; presence is not proof of compatibility.','Review executable paths before trusting them.','')
 foreach($n in @('srcclr.exe','srcclr.bat','srcclr.cmd','git.exe','py.exe','python.exe','node.exe','npm.cmd','dotnet.exe','java.exe','mvn.cmd','gradle.bat')){$p=Find-Installed $n;if(!$p){$p='Not found on PATH'};$lines+="$n : $p"}
 $resolved=Get-Command srcclr -ErrorAction SilentlyContinue;if($resolved){$lines+="Session srcclr: $($resolved.CommandType) -> $($resolved.Name)";if($resolved.CommandType -eq 'Alias'){$lines+="Alias target: $($resolved.Definition)"}}
 $py=Find-Installed 'py.exe';if($py){try{$lines+='';$lines+='Python launcher inventory:';$lines+=@(& $py -0p 2>&1 | ForEach-Object {"$_"})}catch{$lines+='Python inventory failed; check launcher manually.'}}
 if($script:result){$lines+='';$lines+='Repository runtime indicators:';foreach($r in $script:result.Runtimes){$lines+="$($r.Runtime) : $($r.Version) [$($r.Basis)]"}}
 $envOutput.Text=$lines -join "`r`n"
})

# Configuration: never evaluate downloaded text. Use an independently approved local bootstrap.
$configPage=New-Object Windows.Forms.TabPage;$configPage.Text='Veracode configuration';$tabs.TabPages.Add($configPage)
$cfg=New-Object Windows.Forms.FlowLayoutPanel;$cfg.Dock='Fill';$cfg.FlowDirection='TopDown';$cfg.WrapContents=$false;$cfg.AutoScroll=$true;$cfg.Padding=New-Object Windows.Forms.Padding(8);$configPage.Controls.Add($cfg)
function CLabel($t){$l=New-Object Windows.Forms.Label;$l.Text=$t;$l.AutoSize=$true;$cfg.Controls.Add($l)}
function CBox($t){$b=New-Object Windows.Forms.TextBox;$b.Width=360;$b.Text=$t;$cfg.Controls.Add($b);$b}
function CButton($t){$b=New-Object Windows.Forms.Button;$b.Text=$t;$b.AutoSize=$true;$cfg.Controls.Add($b);$b}
CLabel 'Bootstrap file (.ps1): obtain from approved Veracode source and review before use.'
$bootBox=CBox '';$pickBoot=CButton 'Browse for approved bootstrap'
$pickBoot.Add_Click({$d=New-Object Windows.Forms.OpenFileDialog;$d.Filter='PowerShell scripts (*.ps1)|*.ps1';try{if($d.ShowDialog() -eq 'OK'){$bootBox.Text=$d.FileName}}finally{$d.Dispose()}})
CLabel 'Use only a department-approved Veracode PowerShell bootstrap. Integrity is checked before scanning.'
CLabel 'Dependency scope policy'
$policyBox=New-Object Windows.Forms.ComboBox;$policyBox.DropDownStyle='DropDownList';$policyBox.Width=360;[void]$policyBox.Items.Add('Automatic - Broadest supported scope');[void]$policyBox.Items.Add('Veracode default scope');$policyBox.SelectedIndex=0;$cfg.Controls.Add($policyBox)
CLabel 'Automatic policy requests applicable ecosystem scopes; default policy leaves scope directives unset.'
CLabel 'Veracode SCA API token - repository and agent-based SBOM scans'
$tokenBox=CBox '';$tokenBox.UseSystemPasswordChar=$true
$showToken=New-Object Windows.Forms.CheckBox;$showToken.Text='Show token';$showToken.AutoSize=$true;$cfg.Controls.Add($showToken);$showToken.Add_CheckedChanged({$tokenBox.UseSystemPasswordChar= !$showToken.Checked})
$clearToken=CButton 'Clear entered token';$clearToken.Add_Click({$tokenBox.Clear();$showToken.Checked=$false})
$configStatus=New-Object Windows.Forms.Label;$configStatus.AutoSize=$true;$configStatus.MaximumSize=New-Object Drawing.Size(850,0);$cfg.Controls.Add($configStatus)
CLabel 'HMAC API credentials - SBOM REST API only (US Commercial)'
CLabel 'API ID (32 hexadecimal characters)'
$hmacId=CBox ''
CLabel 'API Secret Key (128 hexadecimal characters)'
$hmacSecret=CBox '';$hmacSecret.UseSystemPasswordChar=$true
$showHmac=New-Object Windows.Forms.CheckBox;$showHmac.Text='Show API Secret Key';$showHmac.AutoSize=$true;$cfg.Controls.Add($showHmac);$showHmac.Add_CheckedChanged({$hmacSecret.UseSystemPasswordChar= !$showHmac.Checked})
$testHmac=CButton 'Test API Connection';$testHmac.Add_Click({Test-HmacConnection})
function Join-ConfigRow($controls){
 $index=$cfg.Controls.GetChildIndex($controls[0]);$row=New-Object Windows.Forms.FlowLayoutPanel;$row.AutoSize=$true;$row.AutoSizeMode='GrowAndShrink';$row.WrapContents=$true;$row.MaximumSize=New-Object Drawing.Size(720,0);$row.Margin=New-Object Windows.Forms.Padding(0)
 foreach($control in $controls){$row.Controls.Add($control)};$cfg.Controls.Add($row);$cfg.Controls.SetChildIndex($row,$index)
}
Join-ConfigRow @($bootBox,$pickBoot)
Join-ConfigRow @($tokenBox,$showToken,$clearToken)
Join-ConfigRow @($hmacSecret,$showHmac,$testHmac)
CLabel 'Saved credentials are plaintext. Store locally in a restricted user folder; do not share.'
function Get-ScanToken {return $tokenBox.Text}
# Version policy is a change-control check, not independent engine binary integrity or a version pin.
function Get-AgentVersionPolicy {
 $reference=([string][Environment]::GetEnvironmentVariable('ISO_SCA_VALIDATED_AGENT_VERSION','Machine')).Trim()
 $source='Administrator-configured machine reference'
 if(!$reference){$reference='3.8.128';$source='Built-in SBOM regression reference (not a departmental approval)'}
 $pattern='^(?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5})$'
 if($reference -notmatch $pattern){throw 'Invalid machine setting ISO_SCA_VALIDATED_AGENT_VERSION. Ask an administrator to correct it.'}
 $raw=[string][Environment]::GetEnvironmentVariable('ISO_SCA_BLOCKED_AGENT_VERSIONS','Machine')
 $blocked=@($raw -split '[,;\s]+' | Where-Object {$_} | Select-Object -Unique)
 if(@($blocked|Where-Object {$_ -notmatch $pattern}).Count){throw 'Invalid machine setting ISO_SCA_BLOCKED_AGENT_VERSIONS. Ask an administrator to correct it.'}
 [pscustomobject]@{Reference=$reference;Source=$source;Blocked=$blocked}
}
# Parse the current version only; optional "latest" text is not the running version.
function Get-AgentVersionFromOutput {
 param([string]$Text)
 $versions=@()
 foreach($line in ($Text -split '\r?\n')){
  if($line -match '(?i)^\s*(?:(?:veracode(?:\s+sca)?(?:\s+(?:agent|cli))?|sourceclear(?:\s+agent)?|srcclr|sca\s+agent)(?:\s+version)?\s*[:=]?\s*|version\s*[:=]?\s*)?v?((?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5}))(?:\s+\(latest\s+v?(?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5})\))?\s*$'){$versions+=$Matches[1]}
 }
 $unique=@($versions|Select-Object -Unique)
 if($unique.Count -eq 1){return [string]$unique[0]}
 return ''
}
function Get-AgentVersionPolicyDecision([string]$Detected,[string]$Reference,$Blocked){
 if($Detected -notmatch '^(?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5})$' -or $Reference -notmatch '^(?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5})$'){return 'Blocked - version unavailable or invalid'}
 if($Detected -in @($Blocked)){return 'Blocked - administrator-prohibited version'}
 if([version]$Detected -eq [version]$Reference){return 'Reference match'}
 if([version]$Detected -gt [version]$Reference){return 'Acknowledgement required - newer version'}
 return 'Acknowledgement required - older version'
}
function Get-ReportedScanEngine($Metrics){
 $rows=@($Metrics|Where-Object Metric -eq 'Scan engine')
 if($rows.Count -ne 1){return ''}
 $value=[string]$rows[0].Value
 return (Get-AgentVersionFromOutput $value)
}
function Get-AgentReportVersionCheck([bool]$Allowed,[bool]$Marker,[string]$Detected,[string]$Reported,[bool]$Received){
 if(!$Allowed -or !$Marker){return [pscustomobject]@{Failed=$true;Verification='Not verified - agent scan not authorized'}}
 if(!$Reported){return [pscustomobject]@{Failed=$Received;Verification='Not reported - scan completion unverified'}}
 if([version]$Reported -ne [version]$Detected){return [pscustomobject]@{Failed=$true;Verification='Mismatch - no security conclusion'}}
 [pscustomobject]@{Failed=$false;Verification='Matches pre-scan detected version'}
}
function Write-AgentGateJson([string]$Path,$Data){
 $temporary=$Path+'.tmp'
 [IO.File]::WriteAllText($temporary,($Data|ConvertTo-Json -Depth 5 -Compress),[Text.UTF8Encoding]::new($false))
 # Same directory, atomic publication; unique per-scan request/decision paths.
 [IO.File]::Move($temporary,$Path)
}
function Refresh-AgentPolicyLabel {
 try{
  $policy=Get-AgentVersionPolicy
  $versionReferenceLabel.Text='Version reference: '+$policy.Reference+' | '+$policy.Source
  $versionBlockedLabel.Text='Administrator-prohibited versions: '+$(if($policy.Blocked.Count){$policy.Blocked -join ', '}else{'None configured'})
 }catch{$versionReferenceLabel.Text='Agent version policy invalid; agent scans will be blocked.';$versionBlockedLabel.Text='Ask technical support to review machine-level version settings.'}
}
# Added under Veracode Configuration; no new plaintext config/credential fields.
CLabel 'SCA Agent Version Validation'
$versionReferenceLabel=New-Object Windows.Forms.Label;$versionReferenceLabel.AutoSize=$true;$versionReferenceLabel.MaximumSize=New-Object Drawing.Size(850,0);$cfg.Controls.Add($versionReferenceLabel)
$versionBlockedLabel=New-Object Windows.Forms.Label;$versionBlockedLabel.AutoSize=$true;$versionBlockedLabel.MaximumSize=New-Object Drawing.Size(850,0);$cfg.Controls.Add($versionBlockedLabel)
$agentVersionStatus=New-Object Windows.Forms.Label;$agentVersionStatus.AutoSize=$true;$agentVersionStatus.MaximumSize=New-Object Drawing.Size(850,0);$agentVersionStatus.Text='Detected version: Not checked. Automatically checked before each agent scan.';$cfg.Controls.Add($agentVersionStatus)
$agentReleaseLabel=New-Object Windows.Forms.Label;$agentReleaseLabel.AutoSize=$true;$agentReleaseLabel.MaximumSize=New-Object Drawing.Size(850,0);$agentReleaseLabel.Text='Latest published engine: Not checked yet.';$cfg.Controls.Add($agentReleaseLabel)
$agentReleaseStatusLabel=New-Object Windows.Forms.Label;$agentReleaseStatusLabel.AutoSize=$true;$agentReleaseStatusLabel.MaximumSize=New-Object Drawing.Size(850,0);$agentReleaseStatusLabel.Text='Automatic release check: startup and hourly while open; informational only.';$cfg.Controls.Add($agentReleaseStatusLabel)
$agentReleaseLink=New-Object Windows.Forms.LinkLabel;$agentReleaseLink.AutoSize=$true;$agentReleaseLink.Text='Official Veracode SCA release notes';$cfg.Controls.Add($agentReleaseLink)
$agentReleaseLink.Add_LinkClicked({try{Start-Process 'https://docs.veracode.com/updates/r/c_all_sca'}catch{[void][Windows.Forms.MessageBox]::Show('Unable to open the release notes.','Veracode release notes')}})
CLabel 'Different versions require acknowledgement; unknown and prohibited versions are blocked. REST API is exempt.'
CLabel 'Machine policy (administrator-managed; no version pinning):'
CLabel 'ISO_SCA_VALIDATED_AGENT_VERSION / ISO_SCA_BLOCKED_AGENT_VERSIONS'
Refresh-AgentPolicyLabel

# Published release monitoring is independent of bootstrap/engine execution and scan credentials.
# Only explicit, versioned SCA agent release headings from the official documentation count.
function Get-LatestPublishedAgentRelease {
 param([string]$Html)
 if([string]::IsNullOrWhiteSpace($Html) -or $Html.Length -gt 4194304 -or $Html -notmatch '(?i)</html\s*>'){throw 'Release notes absent, too large, or incomplete.'}
 $timeout=[TimeSpan]::FromSeconds(2)
 $markup=[regex]::Replace($Html,'(?is)<!--.*?-->|<script\b[^>]*>.*?</script\s*>|<style\b[^>]*>.*?</style\s*>','',[Text.RegularExpressions.RegexOptions]::None,$timeout)
 $headings=[regex]::Matches($markup,'(?is)<h([123])\b[^>]*>(.*?)</h\1\s*>',[Text.RegularExpressions.RegexOptions]::None,$timeout)
 $hasTitle=$false;$date='';$releases=@();$unversionedDates=@()
 $versionPattern='(?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5})'
 foreach($heading in $headings){
  $level=$heading.Groups[1].Value
  $plain=[Net.WebUtility]::HtmlDecode([regex]::Replace($heading.Groups[2].Value,'(?s)<[^>]*>',''))
  $plain=([regex]::Replace($plain,'[\u200B\uFEFF]','') -replace '\s+',' ').Trim()
  if($level -eq '1' -and $plain -eq 'Veracode SCA'){$hasTitle=$true;continue}
  if($level -eq '2'){
   $date='';$parsedDate=[datetime]::MinValue
   if([datetime]::TryParseExact($plain,'MMMM d, yyyy',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$parsedDate)){$date=$parsedDate.ToString('yyyy-MM-dd',[Globalization.CultureInfo]::InvariantCulture)}
   continue
  }
  if($level -ne '3' -or !$hasTitle){continue}
  if($plain -match ('(?i)^(?:Veracode\s+)?SCA\s+agent\s+release\s+v?('+$versionPattern+')$')){
   $releases+=[pscustomobject]@{Version=$Matches[1];ReleaseDate=$date}
  }elseif($plain -match '(?i)^(?:Veracode\s+)?SCA\s+agent\s+(?:release|update|enhancement)\b'){
   # Some notes describe an agent update without providing a version. Never invent one.
   if($date){$unversionedDates+=$date}
  }
 }
 if(!$hasTitle -or !$releases.Count){throw 'No explicit SCA agent release headings recognized.'}
 $latest=$releases | Sort-Object -Property @{Expression={[version]$_.Version};Descending=$true},@{Expression={$_.ReleaseDate};Descending=$true} | Select-Object -First 1
 $unversioned=@($unversionedDates | Where-Object { !$latest.ReleaseDate -or [string]::CompareOrdinal($_,$latest.ReleaseDate) -gt 0 } | Sort-Object -Descending | Select-Object -First 1)
 [pscustomobject]@{Version=$latest.Version;ReleaseDate=$latest.ReleaseDate;UnversionedNoteDate=$(if($unversioned.Count){$unversioned[0]}else{''})}
}
function Get-AgentReleaseComparison([string]$Published,[string]$Reference){
 $pattern='^(?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5})$'
 if($Published -notmatch $pattern -or $Reference -notmatch $pattern){return 'Unable to compare versions'}
 if([version]$Published -gt [version]$Reference){return 'New engine release available - regression testing recommended'}
 if([version]$Published -eq [version]$Reference){return 'No newer version listed in official release notes'}
 return 'Published version is below reference - verify release information'
}
function Invoke-AgentReleaseLookup {
 $ErrorActionPreference='Stop'
 $request=$null;$response=$null;$stream=$null;$memory=$null
 try{
  # Fixed official HTTPS URI; no redirects, auth, cookies, executable content, or file writes.
  $request=[Net.HttpWebRequest][Net.WebRequest]::Create('https://docs.veracode.com/updates/r/c_all_sca')
  $request.Method='GET';$request.AllowAutoRedirect=$false;$request.UseDefaultCredentials=$false;$request.Credentials=$null
  $request.UserAgent='ISO-Software-Assessment-ReleaseCheck';$request.Accept='text/html'
  $request.Timeout=10000;$request.ReadWriteTimeout=8000
  $request.AutomaticDecompression=[Net.DecompressionMethods]::GZip -bor [Net.DecompressionMethods]::Deflate
  $request.CachePolicy=[Net.Cache.RequestCachePolicy]::new([Net.Cache.RequestCacheLevel]::Reload)
  $deadline=[DateTime]::UtcNow.AddSeconds(20)
  $response=[Net.HttpWebResponse]$request.GetResponse()
  if([int]$response.StatusCode -ne 200 -or $response.ContentType -notmatch '(?i)^text/html(?:\s*;|$)' -or $response.ContentLength -gt 4194304){throw 'Unexpected documentation response.'}
  $stream=$response.GetResponseStream();$memory=[IO.MemoryStream]::new()
  $buffer=New-Object byte[] 16384
  while($true){
   if([DateTime]::UtcNow -gt $deadline){throw 'Documentation response timed out.'}
   $n=$stream.Read($buffer,0,$buffer.Length)
   if($n -eq 0){break}
   if($memory.Length+$n -gt 4194304){throw 'Documentation response too large.'}
   $memory.Write($buffer,0,$n)
  }
  $html=[Text.Encoding]::UTF8.GetString($memory.ToArray())
  Get-LatestPublishedAgentRelease $html
 }catch{
  # No endpoint response or sensitive data in diagnostics. A failure is informational only.
  throw 'Unable to verify the latest published engine version from the official release notes.'
 }finally{
  if($memory){$memory.Dispose()};if($stream){$stream.Dispose()};if($response){$response.Dispose()};if($request){$request.Abort()}
 }
}

function Get-ApprovedBootstrap {
 $p=$bootBox.Text.Trim();if(![IO.Path]::IsPathRooted($p) -or [IO.Path]::GetExtension($p) -ne '.ps1' -or !(Test-Path -LiteralPath $p -PathType Leaf)){throw 'Select an approved local .ps1 bootstrap.'}
 $p=[IO.Path]::GetFullPath($p);if($script:scanRoot -and $p.StartsWith($script:scanRoot+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Repository-local bootstrap scripts are prohibited.'}
 $script:launcherIntegrityStatus='Bootstrap integrity validation failed.'
 $sig=Get-AuthenticodeSignature -LiteralPath $p -ErrorAction Stop;$actual=(Get-FileHash -LiteralPath $p -Algorithm SHA256 -ErrorAction Stop).Hash
 # Machine-level setting must be provisioned independently by an administrator.
 $expected=[string][Environment]::GetEnvironmentVariable('ISO_SCA_APPROVED_SHA256','Machine');$expected=$expected.Trim()
 if($expected -and ($expected -notmatch '^[a-fA-F0-9]{64}$' -or $actual -ne $expected)){throw 'Approved SHA-256 does not match.'}
 if($sig.Status -eq 'HashMismatch'){throw 'Bootstrap digital signature indicates modified content. Scan blocked.'}
 if($sig.Status -ne 'Valid' -and $sig.Status -ne 'NotSigned' -and !$expected){throw ('Bootstrap signature validation failed: '+$sig.Status)}
 if((Get-ExecutionPolicy) -eq 'AllSigned' -and $sig.Status -ne 'Valid'){throw 'AllSigned requires a valid signature; hash approval does not override policy.'}
 $script:launcherIntegrityStatus=if($expected){'Bootstrap integrity verified: administrator-approved SHA-256 match.'}elseif($sig.Status -eq 'Valid'){'Bootstrap integrity verified: valid digital signature.'}else{'WARNING: Veracode PowerShell bootstrap integrity has not been independently verified. Scan permitted; use only a department-approved bootstrap obtained from an official Veracode source.'}
 $script:approvedLauncherHash=$actual
 $configStatus.Text=$script:launcherIntegrityStatus
 return $p
}

$scanPage=New-Object Windows.Forms.TabPage;$scanPage.Text='SCA execution';$tabs.TabPages.Add($scanPage)
$layout=New-Object Windows.Forms.TableLayoutPanel;$layout.Dock='Fill';$layout.ColumnCount=1;$layout.AutoSize=$false;[void]$layout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Percent,100)));$layout.RowCount=6;$scanPage.Controls.Add($layout)
foreach($h in @(30,26,32,44,0)){[void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::Absolute,$h)))};[void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::Percent,100)))
function ScanLabel($text,$row){$l=New-Object Windows.Forms.Label;$l.Text=$text;$l.Dock='Fill';$layout.Controls.Add($l,0,$row)}
$methodLabel=New-Object Windows.Forms.Label;$methodLabel.Dock='Fill';$methodLabel.Text='Repository Quick Scan: supported dependency evidence; no application build; coverage may be limited.';$layout.Controls.Add($methodLabel,0,0)
ScanLabel 'Python requirements file (optional; automatic uses default agent discovery)' 1
$scopeCaption=$layout.GetControlFromPosition(0,1)
$sbomInfo=New-Object Windows.Forms.TextBox;$sbomInfo.Multiline=$true;$sbomInfo.ReadOnly=$true;$sbomInfo.ScrollBars='Vertical';$sbomInfo.Dock='Fill';$sbomInfo.Visible=$false;$layout.Controls.Add($sbomInfo,0,1);$layout.SetRowSpan($sbomInfo,2)
$scopeBox=New-Object Windows.Forms.ComboBox;$scopeBox.Dock='None';$scopeBox.Anchor='Top, Left';$scopeBox.Width=460;$scopeBox.DropDownWidth=460;$scopeBox.DropDownStyle='DropDownList';[void]$scopeBox.Items.Add('Automatic repository discovery');$scopeBox.SelectedIndex=0;$scopeBox.Enabled=$false;$layout.Controls.Add($scopeBox,0,2)
$scanBar=New-Object Windows.Forms.FlowLayoutPanel;$scanBar.Dock='Fill';$layout.Controls.Add($scanBar,0,3)
$startScan=New-Object Windows.Forms.Button;$startScan.Text='Run Repository SCA (Quick Scan)';$startScan.AutoSize=$true;$scanBar.Controls.Add($startScan)
$scanChoice=New-Object Windows.Forms.ComboBox;$scanChoice.DropDownStyle='DropDownList';$scanChoice.Width=285;$scanChoice.DropDownWidth=350;[void]$scanChoice.Items.Add('Repository SCA (Quick Scan)');[void]$scanChoice.Items.Add('Repository SCA (Full Scan)');[void]$scanChoice.Items.Add('SBOM SCA (REST API)');[void]$scanChoice.Items.Add('SBOM SCA (Quick Scan)');$scanChoice.SelectedIndex=0;$bar.Controls.Add($scanChoice)

$cancelScan=New-Object Windows.Forms.Button;$cancelScan.Text='Cancel scan';$cancelScan.AutoSize=$true;$cancelScan.Enabled=$false;$scanBar.Controls.Add($cancelScan)
$scanStatus=New-Object Windows.Forms.Label;$scanStatus.Dock='Fill';$scanStatus.Text='Not performed';$scanStatus.Visible=$false;$layout.Controls.Add($scanStatus,0,4)
$scanOutput=New-Object Windows.Forms.TextBox;$scanOutput.Dock='Fill';$scanOutput.Multiline=$true;$scanOutput.ReadOnly=$true;$scanOutput.ScrollBars='Both';$scanOutput.WordWrap=$false;$layout.Controls.Add($scanOutput,0,5)
# Structured results are derived from the complete log, not the live tail.
function Parse-SCA($out,$err,$code,$cancelled){
 $metrics=@();$issues=@();$collectors=@();$warnings=@();$url='';$id=''
 foreach($line in ($out -split '\r?\n')){
  if($line -match '^\s*(Total Libraries|Direct Libraries|Transitive Libraries|Vulnerable Libraries|Third Party Code|With Vulnerable Methods|Critical Risk Vulnerabilities|High Risk Vulnerabilities|Medium Risk Vulnerabilities|Low Risk Vulnerabilities|Unique Library Licenses|Unique Libraries .+?|Analysis time|Scan engine|Package Manager\(s\))\s{2,}(.+?)\s*$'){$metrics+=[pscustomobject]@{Metric=$Matches[1];Value=$Matches[2]}}
  if($line -match '^\s*Scan ID\s{2,}([a-fA-F0-9-]+)'){$id=$Matches[1]}
  if($line -match '^\s*Full Report Details\s+(https://sca\.analysiscenter\.veracode\.com/[^\s]+)\s*$'){$url=$Matches[1]}
  if($line -match '^\s*(\d+)\s{2,}(Vulnerability|Outdated Library)\s{2,}([\d.]+)\s{2,}(.+?)\s{2,}(.+?)\s*$'){$issues+=[pscustomobject]@{IssueID=$Matches[1];Type=$Matches[2];Severity=$Matches[3];Description=$Matches[4];Component=$Matches[5]}}
  if($line -match 'Collector "([^"]+)" (started|completed)'){ $name=$Matches[1];$status=$Matches[2];$existing=@($collectors|Where-Object Collector -eq $name);if($existing.Count){foreach($entry in $existing){$entry.Status=$status+'; coverage unverified'}}else{$collectors+=[pscustomobject]@{Collector=$name;Status=$status+'; coverage unverified'}} }
  if($line -match '(?i)Running the (.+?) scanner'){$collectors+=[pscustomobject]@{Collector=$Matches[1];Status='Invoked; coverage unverified'}}
  if($line -match '(?i)^\s*(?:\d{4}-\d{2}-\d{2}[/ T]\S+\s+\S+\s+)?(?:WARN(?:ING)?|ERROR|FATAL)(?:\s|:|$)|^\s*Attempt to invoke .+ failed; falling back|^\s*Collector .+ failed'){$warnings+=[pscustomobject]@{Message=$line}}
 }
 $combined=$out+"`n"+$err
 if($combined -match '(?im)^Bootstrap integrity: (WARNING: [^\r\n]+)'){$warnings+=[pscustomobject]@{Message=$Matches[1]}}
 if($combined -match '(?i)Dynamic call graph analysis skipped because vulnerable methods skipped|vulnerable method(?:s| analysis) (?:was |were )?skipped|vulnerable method analysis (?:is )?not supported'){
  $metrics=@($metrics|Where-Object Metric -ne 'With Vulnerable Methods')
  $metrics+=[pscustomobject]@{Metric='Vulnerable Method Analysis';Value='Not performed (agent reported analysis skipped)'}
 }
 if($out -match '(?i)Attempt to invoke npm failed; falling back to lockfile'){foreach($c in $collectors){if($c.Collector -eq 'NPM'){$c.Status='Lockfile fallback; coverage unverified'}}}
 $cleanErr=Remove-ProgressXml $err
 if($cleanErr.Trim()){$warnings+=[pscustomobject]@{Message='Non-progress stderr present; inspect diagnostic log.'}}
 $received=($id -and $out -match '(?m)^Processing results complete\s*$')
 $state='Failed or incomplete; inspect logs'
 if($cancelled){$state='Cancelled; verify child processes stopped'}elseif($received){if($null -eq $code){$state='Results received - exit unverified'}elseif($code -ne 0){$state='Results received - nonzero exit; investigate'}elseif($warnings.Count){$state='Completed with warnings'}else{$state='Completed; coverage unverified'}}elseif(($out+"`n"+$err) -match '(?i)Veracode SCA found no library dependencies'){$state='Assessment incomplete - No dependencies collected'}elseif($code -eq 0){$state='Assessment incomplete - Report not confirmed'}
 [pscustomobject]@{Status=$state;Metrics=$metrics;Issues=$issues;Collectors=$collectors;Warnings=$warnings;Url=$url;ScanID=$id;Received=[bool]$received}
}
# Single-file input; never trust a successful overall scan or a zero-library result alone.
function Assert-AgentSbomInput([string]$root,[string]$file,[string]$hash){
 $dir=Get-Item -LiteralPath $root -Force -ErrorAction Stop
 if(!$dir.PSIsContainer -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'SBOM workspace is not a regular directory.'}
 $children=@(Get-ChildItem -LiteralPath $root -Force -ErrorAction Stop)
 if($children.Count -ne 1 -or $children[0].PSIsContainer -or ($children[0].Attributes -band [IO.FileAttributes]::ReparsePoint) -or $children[0].FullName -cne $file){throw 'Agent SBOM workspace must contain exactly the imported regular SBOM file. Reimport the SBOM.'}
 if($children[0].Name -notmatch '(?i)(bom|spdx)\.json$' -or $children[0].Length -gt 20MB -or (Get-FileHash -LiteralPath $file -Algorithm SHA256 -ErrorAction Stop).Hash -ne $hash){throw 'Working SBOM integrity or filename check failed. Reimport the original file.'}
}
function Get-AgentSbomFindings($parsed,[string]$out){
 $rows=New-Object 'System.Collections.Generic.List[object]'
 $inPublic=$false
 foreach($line in ($out -split '\r?\n')){
  if($line -match '^\s*Vulnerabilities\s*-\s*Public Data\s*$'){$inPublic=$true;continue}
  if(!$inPublic){continue}
  if($line -match '^\s*(?:Licenses|Issues|Outdated Libraries|Summary Report)\s*$'){$inPublic=$false;continue}
  if($line -match '^\s*(CVE-[0-9]{4}-[0-9]{4,})\s{2,}((?:Critical|High|Medium|Low|Unknown) Risk)\s{2,}(.+?)\s{2,}(.+?)\s*$'){
   $cve=$Matches[1];$risk=$Matches[2];$description=$Matches[3];$component=$Matches[4]
   $linked=@($parsed.Issues|Where-Object {$_.Type -eq 'Vulnerability' -and $_.Component -ceq $component -and $_.Description -match ('(?i)(?<![A-Za-z0-9_-])'+[regex]::Escape($cve)+'(?![A-Za-z0-9_-])')})
   $rows.Add([pscustomobject]@{CVE=$cve;Risk=$risk;Description=$description;Component=$component;IssueID=($linked.IssueID -join '; ');Score=($linked.Severity -join '; ');Evidence='Public vulnerability table'})
  }
 }
 foreach($issue in @($parsed.Issues|Where-Object Type -eq 'Vulnerability')){
  $ids=@([regex]::Matches([string]$issue.Description,'(?i)CVE-[0-9]{4}-[0-9]{4,}')|ForEach-Object Value|Select-Object -Unique)
  $found=@($rows|Where-Object {$_.Component -ceq $issue.Component -and $_.CVE -cin $ids})
  if(!$found.Count){$rows.Add([pscustomobject]@{CVE=($ids -join '; ');Risk='Not provided in public table';Description=$issue.Description;Component=$issue.Component;IssueID=$issue.IssueID;Score=$issue.Severity;Evidence='Issues table'})}
 }
 return $rows.ToArray()
}
function Get-AgentSbomAssessment($parsed,[string]$out,[string]$err,$code,[bool]$cancelled){
 $combined=$out+"`n"+$err
 $reason=@()
 $total=@($parsed.Metrics|Where-Object Metric -eq 'Total Libraries')
 $count=0
 $positive=($total.Count -eq 1 -and [int]::TryParse(([string]$total[0].Value).Replace(',',''),[ref]$count) -and $count -gt 0)
 $pm=@($parsed.Metrics|Where-Object Metric -eq 'Package Manager(s)'|ForEach-Object Value)
 if($cancelled){$reason+='Scan cancelled locally.'}
 if($null -eq $code -or $code -ne 0){$reason+='Agent exit not successful.'}
 if(!$parsed.Received){$reason+='Scan ID and completed-results marker not confirmed.'}
 if(!$positive){$reason+='Positive identified library count not confirmed.'}
 if($pm.Count -ne 1 -or $pm[0].Trim() -notmatch '(?i)^SBOM File Quickscan$'){$reason+='Exclusive SBOM package-manager evidence not confirmed.'}
 if($combined -match '(?i)Cannot find root|Cannot proceed with graph creation|Evidence set is empty after collection|found no library dependencies|(?:CycloneDxGraphBuilder|SpdxGraphBuilder)[^\r\n]*(?:ERROR|exception|failed)|(?:failed|unable) to (?:parse|read|process)[^\r\n]*SBOM|Collector "SBOM File Quickscan"[^\r\n]*failed'){$reason+='Agent reported SBOM graph, parsing or evidence collection failure.'}
 if($combined -match '(?i)Working SBOM (?:integrity|changed)|Agent SBOM workspace'){$reason+='Working SBOM integrity/isolation check failed.'}
 if($reason.Count){return [pscustomobject]@{Status='Assessment not completed - No security conclusion';Guidance=($reason -join ' ');Count=$null}}
 $status=if($parsed.Warnings.Count){'Completed with warnings - coverage unverified'}else{'Completed - coverage unverified'}
 [pscustomobject]@{Status=$status;Guidance='Positive library count and SBOM collector confirmed. Compare the declared inventory with the Veracode report; aggregate totals do not establish component-level matching or full coverage.';Count=$count}
}
function Remove-ProgressXml($text){
 # Suppress only XML documents containing exclusively progress objects; retain other streams.
 if($text -match '^#< CLIXML\s*([\s\S]+)$'){try{$xml=[xml]$Matches[1];$nodes=@($xml.DocumentElement.ChildNodes|Where-Object {$_.NodeType -eq 'Element'});if($nodes.Count -and !@($nodes|Where-Object {$_.GetAttribute('S') -ne 'progress'}).Count){return ''}}catch{}}
 return [string]$text
}
$resultsPage=New-Object Windows.Forms.TabPage;$resultsPage.Text='Scan results';$tabs.TabPages.Add($resultsPage)
$resultBar=New-Object Windows.Forms.FlowLayoutPanel;$resultBar.Dock='Top';$resultBar.Height=0;$resultBar.Visible=$false
$openReport=New-Object Windows.Forms.Button;$openReport.Text='Open Veracode report';$openReport.AutoSize=$true;$openReport.Enabled=$false;$openReport.Visible=$false
$resultStatus=New-Object Windows.Forms.Label;$resultStatus.Dock='Top';$resultStatus.Height=32;$resultStatus.Text='No scan results yet.'
$resultTabs=New-Object Windows.Forms.TabControl;$resultTabs.Dock='Fill';$resultsPage.Controls.Add($resultTabs);$resultsPage.Controls.Add($resultStatus);$resultsPage.Controls.Add($resultBar)
$resultPages=@{}
foreach($name in @('SCA summary','SCA vulnerabilities','SCA outdated libraries','SCA collectors','SCA warnings','SBOM Components')){
 $page=New-Object Windows.Forms.TabPage;$page.Text=$name;$resultTabs.TabPages.Add($page);$resultPages[$name]=$page;$g=New-Object Windows.Forms.DataGridView;$g.ShowCellToolTips=$false;$g.Dock='Fill';$g.ReadOnly=$true;$g.AllowUserToAddRows=$false;$g.AutoSizeColumnsMode='Fill';$g.DefaultCellStyle.WrapMode='True';$g.AutoSizeRowsMode='AllCells';$page.Controls.Add($g);$grids[$name]=$g
}
$sbomPage=$resultPages['SBOM Components']
$sbomGrid=$grids['SBOM Components']
$sbomPage.Controls.Remove($sbomGrid)
$sbomLayout=New-Object Windows.Forms.TableLayoutPanel
$sbomLayout.Dock='Fill';$sbomLayout.ColumnCount=1;$sbomLayout.RowCount=2
[void]$sbomLayout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Percent,100)))
[void]$sbomLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::AutoSize)))
[void]$sbomLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::Percent,100)))
$sbomLicenseNotice=New-Object Windows.Forms.Label;$sbomLicenseNotice.AutoSize=$true;$sbomLicenseNotice.Dock='Fill';$sbomLicenseNotice.Text='Double-click a component for details. Version interpretation does not establish installed versions or vulnerability coverage.'
$sbomLayout.Controls.Add($sbomLicenseNotice,0,0);$sbomLayout.Controls.Add($sbomGrid,0,1);$sbomPage.Controls.Add($sbomLayout)
$sbomGrid.SelectionMode='FullRowSelect';$sbomGrid.MultiSelect=$false
function Show-AssessmentRecordDetails($item,[string]$title,[string]$notice){
 if(!$item -or $script:appClosing){return}
 $dialog=New-Object Windows.Forms.Form
 try{
  $dialog.Text=$title;$dialog.Font=$form.Font;$dialog.AutoScaleMode='Dpi';$dialog.StartPosition='CenterParent';$dialog.Size=New-Object Drawing.Size(760,560);$dialog.MinimumSize=New-Object Drawing.Size(420,300)
  $details=New-Object Windows.Forms.TextBox;$details.Multiline=$true;$details.ReadOnly=$true;$details.WordWrap=$true;$details.ScrollBars='Vertical';$details.Dock='Fill'
  $details.Text=(@($item.PSObject.Properties|ForEach-Object {$_.Name+': '+[string]$_.Value})+@(if($notice){'';$notice})) -join "`r`n`r`n"
  $buttons=New-Object Windows.Forms.FlowLayoutPanel;$buttons.Dock='Bottom';$buttons.AutoSize=$true;$buttons.AutoSizeMode='GrowAndShrink';$buttons.WrapContents=$true
  $copy=New-Object Windows.Forms.Button;$copy.Text='Copy Details';$copy.AutoSize=$true;$buttons.Controls.Add($copy)
  $copy.Add_Click({try{[Windows.Forms.Clipboard]::SetText($details.Text)}catch{[void][Windows.Forms.MessageBox]::Show('Clipboard unavailable. Select and copy text manually.')}})
  if($title -eq 'Vulnerability Details'){
   $ids=@(Get-AssessmentCveIds ([string]($item.PSObject.Properties.Value -join ' ')) | Select-Object -Unique)
   if($ids.Count){
    $cvePicker=New-Object Windows.Forms.ComboBox;$cvePicker.DropDownStyle='DropDownList';$cvePicker.Width=180
    foreach($id in $ids){[void]$cvePicker.Items.Add($id)};$cvePicker.SelectedIndex=0;$buttons.Controls.Add($cvePicker)
    $openCve=New-Object Windows.Forms.Button;$openCve.Text='Open NVD';$openCve.AutoSize=$true;$buttons.Controls.Add($openCve)
    $openCve.Add_Click({Open-AssessmentCve ([string]$cvePicker.SelectedItem)})
   }
  }
  $close=New-Object Windows.Forms.Button;$close.Text='Close';$close.DialogResult='Cancel';$buttons.Controls.Add($close);$dialog.CancelButton=$close
  $dialog.Controls.Add($details);$dialog.Controls.Add($buttons);[void]$dialog.ShowDialog($form)
 }finally{$dialog.Dispose()}
}
$sbomGrid.Add_CellDoubleClick({param($sender,$e)
 if($e.RowIndex -lt 0 -or $e.RowIndex -ge $sender.Rows.Count){return}
 Show-AssessmentRecordDetails $sender.Rows[$e.RowIndex].DataBoundItem 'Component Details' 'Version interpretation is informational; actual installed versions and vulnerability coverage are not established. Returned inventory is not proof of matching.'
})
# Shared vulnerability grid: agent CVEs appear in Description, SBOM CVEs in CVE.
function Open-AssessmentCve([string]$id){
 if($id -cmatch '^CVE-[0-9]{4}-[0-9]{4,}$'){
  try{Start-Process -FilePath ('https://nvd.nist.gov/vuln/detail/'+$id) -ErrorAction Stop}catch{[void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'Unable to open NVD')}
 }
}
function Invoke-AssessmentCveCell($grid,[int]$row,[int]$column){
 if($script:appClosing -or $grid.IsDisposed -or $row -lt 0 -or $row -ge $grid.Rows.Count -or $column -lt 0 -or $column -ge $grid.Columns.Count -or $grid.Columns[$column].DataPropertyName -notin @('CVE','Description')){return}
 $ids=@(Get-AssessmentCveIds ([string]$grid.Rows[$row].Cells[$column].Value) | Select-Object -Unique)
 if($ids.Count -eq 1){Open-AssessmentCve $ids[0]}
 elseif($ids.Count -gt 1){
  $menu=New-Object Windows.Forms.ContextMenuStrip
  foreach($id in $ids){$entry=$menu.Items.Add($id);$entry.Tag=$id;$entry.Add_Click({param($sender,$e) Open-AssessmentCve ([string]$sender.Tag)})}
  $menu.Add_Closed({param($sender,$e) $sender.Dispose()})
  $rect=$grid.GetCellDisplayRectangle($column,$row,$true);$menu.Show($grid,(New-Object Drawing.Point($rect.Left,$rect.Bottom)))
 }
}
$cveGrid=$grids['SCA vulnerabilities']
$cveGrid.Add_CellFormatting({param($sender,$e)
 if($e.RowIndex -ge 0 -and $e.RowIndex -lt $sender.Rows.Count -and $e.ColumnIndex -ge 0 -and $e.ColumnIndex -lt $sender.Columns.Count -and $sender.Columns[$e.ColumnIndex].DataPropertyName -in @('CVE','Description') -and @(Get-AssessmentCveIds ([string]$e.Value)).Count){
  $e.CellStyle.ForeColor=[Drawing.Color]::RoyalBlue
 }
})
$cveGrid.Add_CellDoubleClick({param($sender,$e)
 if($e.RowIndex -lt 0 -or $e.RowIndex -ge $sender.Rows.Count){return}
 Show-AssessmentRecordDetails $sender.Rows[$e.RowIndex].DataBoundItem 'Vulnerability Details' 'Reported findings are assessment evidence, not a determination of environmental risk or complete coverage.'
})
$cveGrid.Add_KeyDown({param($sender,$e)
 if($e.KeyCode -eq [Windows.Forms.Keys]::Enter -and $sender.CurrentCell -and $sender.Columns[$sender.CurrentCell.ColumnIndex].DataPropertyName -in @('CVE','Description') -and @(Get-AssessmentCveIds ([string]$sender.CurrentCell.Value)).Count){$e.Handled=$true;$e.SuppressKeyPress=$true;Invoke-AssessmentCveCell $sender $sender.CurrentCell.RowIndex $sender.CurrentCell.ColumnIndex}
})
$openReport.Add_Click({if($script:reportUrl -match '^https://sca\.analysiscenter\.veracode\.com/[^\s]+$'){Start-Process $script:reportUrl}})
$debugBox=New-Object Windows.Forms.CheckBox;$debugBox.Text='Debug';$debugBox.AutoSize=$true;$scanBar.Controls.Add($debugBox)
$activity=New-Object Windows.Forms.Panel;$activity.Size=New-Object Drawing.Size(140,18);$activity.Visible=$false;$scanBar.Controls.Add($activity)
function Read-ScanLog($path,$tail){if(!(Test-Path -LiteralPath $path)){return ''};$fs=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite);try{if($tail){[void]$fs.Seek([Math]::Max(0,$fs.Length-65536),[IO.SeekOrigin]::Begin)};$reader=New-Object IO.StreamReader($fs);return $reader.ReadToEnd()}finally{$fs.Dispose()}}
# Graphical spinner: independent UI timer, no external image or executable.
$spinner=New-Object Windows.Forms.Panel;$spinner.Size=New-Object Drawing.Size(26,26);$spinner.Margin=New-Object Windows.Forms.Padding(4,4,2,4);$spinner.Visible=$false;$scanBar.Controls.Add($spinner)
$script:spinnerAngle=0
$paintSpinner={param($sender,$e)
 $e.Graphics.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
 $diameter=[Math]::Max(1,[Math]::Min($sender.ClientSize.Width,$sender.ClientSize.Height)-8)
 $rect=New-Object Drawing.RectangleF(4,4,$diameter,$diameter)
 $track=New-Object Drawing.Pen([Drawing.SystemColors]::ControlDark,3)
 $arc=New-Object Drawing.Pen([Drawing.Color]::FromArgb(35,112,190),3)
 try{$e.Graphics.DrawEllipse($track,$rect);$e.Graphics.DrawArc($arc,$rect,[single]$script:spinnerAngle,[single]100)}finally{$track.Dispose();$arc.Dispose()}
}
$spinner.Add_Paint($paintSpinner);$discoverySpinner.Add_Paint($paintSpinner)
# Shared indeterminate activity bar; no native marquee or percentage semantics.
$script:barPhase=0
$paintActivityBar={param($sender,$e)
 $w=$sender.ClientSize.Width;$h=$sender.ClientSize.Height
 if($w -lt 4 -or $h -lt 4){return}
 $track=New-Object Drawing.SolidBrush([Drawing.SystemColors]::ControlLight)
 $segment=New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(35,112,190))
 try{
  $e.Graphics.FillRectangle($track,1,1,($w-2),($h-2))
  $length=[Math]::Max(1,[int](($w-2)*0.30))
  $x=[int](($w-2+$length)*$script:barPhase/100.0)-$length+1
  $left=[Math]::Max(1,$x);$right=[Math]::Min($w-1,$x+$length)
  if($right -gt $left){$e.Graphics.FillRectangle($segment,$left,2,($right-$left),($h-4))}
  $e.Graphics.DrawRectangle([Drawing.SystemPens]::ControlDark,0,0,($w-1),($h-1))
 }finally{$track.Dispose();$segment.Dispose()}
}
$activity.Add_Paint($paintActivityBar);$discoveryProgress.Add_Paint($paintActivityBar)
function Update-ActivityFrame($icon,$bar){
 $script:spinnerAngle=($script:spinnerAngle+30)%360
 $script:barPhase=($script:barPhase+5)%100
 $icon.Invalidate();$bar.Invalidate()
}

$spinnerTimer=New-Object Windows.Forms.Timer;$spinnerTimer.Interval=80
$spinnerTimer.Add_Tick({
 if($script:appClosing -or !$script:scanProcess){$spinnerTimer.Stop();return}
 try{Update-ActivityFrame $spinner $activity}catch{Write-AppFault 'Scan animation timer' $_;$spinnerTimer.Stop()}
})

$script:busyOperation=$false
$script:progressState=[hashtable]::Synchronized(@{Stage=''})
$discoveryTimer=New-Object Windows.Forms.Timer;$discoveryTimer.Interval=80
$discoveryTimer.Add_Tick({
 if($script:appClosing -or !$script:busyOperation){$discoveryTimer.Stop();return}
 try{
 Update-ActivityFrame $discoverySpinner $discoveryProgress
 $elapsed=(Get-Date)-$script:discoveryStarted
 $status.Text=$script:progressState.Stage+' | '+$elapsed.ToString('hh\:mm\:ss')
 }catch{Write-AppFault 'Discovery animation timer' $_;$discoveryTimer.Stop()}
})
function Start-DiscoveryActivity($stage){
 $script:busyOperation=$true;$script:discoveryStarted=Get-Date;$script:progressState.Stage=$stage
 $script:lockedControls=@($source,$ref,$run,$save,$cleanup,$scanChoice,$configPage,$startScan,$readyButton,$logButton,$openReport,$scopeBox,$debugBox,$readyScope)
 $script:lockedStates=@($script:lockedControls|ForEach-Object {$_.Enabled})
 foreach($control in $script:lockedControls){$control.Enabled=$false}
 $discoverySpinner.Visible=$true;$discoveryProgress.Visible=$true;$script:barPhase=25;$script:spinnerAngle=0;$discoveryProgress.Invalidate();$discoveryTimer.Start()
}
function Stop-DiscoveryActivity {
 $discoveryTimer.Stop();$discoverySpinner.Visible=$false;$discoveryProgress.Visible=$false
 for($i=0;$i -lt $script:lockedControls.Count;$i++){$script:lockedControls[$i].Enabled=$script:lockedStates[$i]}
 $elapsed=(Get-Date)-$script:discoveryStarted
 if($script:result -and $scanChoice.SelectedIndex -eq 0){$status.Text=$scanStatus.Text}
 if($script:result -and $scanChoice.SelectedIndex -eq 1){$status.Text=if($readyNote.Text -like 'Assessment failed:*'){'Readiness assessment failed.'}else{'Repository discovery completed. Review Scan Readiness.'}}
 $status.Text+=' | '+$elapsed.ToString('hh\:mm\:ss')
 $script:busyOperation=$false;$run.Enabled=$true;$save.Enabled=($null -ne $script:result);$cleanup.Enabled=($script:ownedRoots.Count -gt 0 -or $null -ne $script:result)
 Update-ScanButtonState
 $readyButton.Enabled=($scanChoice.SelectedIndex -eq 1 -and $null -ne $script:result);$scopeBox.Enabled=($scanChoice.SelectedIndex -eq 1 -and $scopeBox.Items.Count -gt 1)
 $logButton.Enabled=([bool]$script:logFolder);$openReport.Enabled=([bool]$script:reportUrl)
}
function Invoke-DiscoveryWorker($inputPath,$revision){
 $ps=[PowerShell]::Create()
 try{
  $defs=@'
function Discover($root) {
 $rows = New-Object 'System.Collections.Generic.List[object]'
 $rules = @(
 @('^requirements.*\.txt$|^setup\.(py|cfg)$','Python / pip','Full SCA'),
 @('^pyproject\.toml$','Python project','Inspect build backend and lock file'),
 @('^poetry\.lock$|^Pipfile\.lock$','Python lock file','Evaluate Quick SCA'),
 @('^Pipfile$','Pipenv','Resolve or inspect lock file'),
 @('^package\.json$','JavaScript / npm ecosystem','Full SCA or supported lock-file Quick SCA'),
 @('^(package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-lock\.yaml)$','JavaScript lock file','Verify Quick SCA support for lock format'),
 @('\.(csproj|fsproj|vbproj)$|^packages\.config$','NuGet','Full SCA or supported artifact/lock scan'),
 @('^packages\.lock\.json$|^project\.assets\.json$','NuGet resolved inventory','Evaluate Quick SCA'),
 @('^pom\.xml$','Maven','Full SCA; compilation only if needed'),
 @('^build\.gradle(\.kts)?$','Gradle','Full SCA'),
 @('^go\.(mod|sum)$','Go modules','Evaluate supported Go collector'),
 @('^Cargo\.(toml|lock)$','Cargo','Verify collector support'),
 @('^composer\.(json|lock)$','Composer','Verify collector support'),
 @('^Gemfile(\.lock)?$','Bundler','Verify collector support'),
 @('^Dockerfile.*$|^Containerfile.*$|^.*compose.*\.ya?ml$','Container configuration','Assess actual container image and OS packages'),
 @('\.(dll|exe|jar|war|so|dylib|whl|nupkg|a|lib|zip|tgz|gz)$','Binary or archive','Artifact SCA where supported; integrity review'),
 @('\.(pt|pth|onnx|safetensors|pkl|gguf)$','Model or serialized artifact','Model provenance, licensing and safe loading review'),
 @('^\.gitmodules$','Git submodule','Review external repository separately'),
 @('\.(ps1|sh|bat|cmd|psd1)$','Script or module','Review downloads, execution and external modules'),
 @('^\.ruby-version$|^\.python-version$|^\.nvmrc$|^\.node-version$|^global\.json$|^\.tool-versions$|^runtime\.txt$','Runtime configuration','Validate required runtime'),
 @('^LICENSE.*$|^COPYING.*$|^NOTICE.*$','License evidence','Review license obligations')
 )
 $runtime=New-Object 'System.Collections.Generic.List[object]'; $commands=New-Object 'System.Collections.Generic.List[object]'; $licenses=New-Object 'System.Collections.Generic.List[object]'; $langs=@{}; $stack=New-Object 'System.Collections.Generic.Stack[string]'; $stack.Push($root); $count=0; $warnings=@()
 while($stack.Count -gt 0){
  $dir=$stack.Pop()
  try {$items=Get-ChildItem -LiteralPath $dir -Force -ErrorAction Stop} catch {$warnings += "Unreadable directory (possible path length or access limitation): $dir"; continue}
  foreach($f in $items){
   if($f.Attributes -band [IO.FileAttributes]::ReparsePoint){$warnings += "Skipped link: $($f.FullName)";continue}
   if($f.PSIsContainer){if($f.Name -ne '.git'){$stack.Push($f.FullName)};continue}
   $count++; $rel=$f.FullName.Substring($root.Length).TrimStart([char[]]@('\','/'))
   $ext=$f.Extension.ToLowerInvariant(); if($ext -in @('.py','.js','.jsx','.ts','.tsx','.cs','.java','.kt','.go','.rs','.php','.rb','.ps1','.sh','.c','.cpp','.h','.swift','.vb')){if(!$langs.ContainsKey($ext)){$langs[$ext]=0};$langs[$ext]++}
   if($count % 100 -eq 0){$progressState.Stage="Identifying dependency files: $count files inspected..."}
   # Read-only version evidence from selected configuration files.
   if($f.Length -le 1048576 -and ($f.Name -in @('maven-wrapper.properties','gradle-wrapper.properties','.tool-versions','rust-toolchain.toml') -or $rel -match '^\.github[\\/]workflows[\\/].+\.ya?ml$')){
    try{
     $vc=Get-Content -LiteralPath $f.FullName -Raw -ErrorAction Stop
     $patterns=@()
     switch($f.Name){
      'maven-wrapper.properties' {$patterns+=,@('Maven','apache-maven-(\d+\.\d+\.\d+)-bin','Version specified in build settings')}
      'gradle-wrapper.properties' {$patterns+=,@('Gradle','gradle-(\d+(?:\.\d+){1,2})-(?:bin|all)','Version specified in build settings')}
      '.tool-versions' {foreach($pair in @(@('java','Java JDK'),@('python','Python'),@('nodejs','Node.js'),@('maven','Maven'),@('gradle','Gradle'),@('ruby','Ruby'),@('golang','Go'),@('php','PHP'))){$patterns+=,@($pair[1],('(?m)^'+$pair[0]+'\s+(\d+(?:\.\d+){0,2})\s*$'),'Tool version configuration')}}
      'rust-toolchain.toml' {$patterns+=,@('Cargo','(?m)^\s*channel\s*=\s*["''](\d+\.\d+\.\d+)["'']','Rust toolchain configuration')}
      default {foreach($pair in @(@('java-version','Java JDK'),@('python-version','Python'),@('node-version','Node.js'),@('dotnet-version','.NET SDK'),@('go-version','Go'),@('ruby-version','Ruby'))){$patterns+=,@($pair[1],('(?m)^\s*'+$pair[0]+'\s*:\s*["'']?(\d+(?:\.\d+){0,2})["'']?\s*(?:#.*)?$'),'CI version observed; not a mandatory requirement')}}
     }
     foreach($pat in $patterns){foreach($vm in [regex]::Matches([string]$vc,$pat[1])){$runtime.Add([pscustomobject]@{Runtime=$pat[0];Version=$vm.Groups[1].Value;Basis=$pat[2];Path=$rel;Line=''})}}
    }catch{$warnings += "Version evidence unreadable: $rel"}
   }
   $interesting=$f.Name -match '^(Dockerfile|Containerfile|package\.json$|pyproject\.toml$|setup\.(py|cfg)$|\.python-version$|\.nvmrc$|\.node-version$|global\.json$|\.tool-versions$|runtime\.txt$|LICENSE|COPYING|NOTICE|pom\.xml$|build\.gradle|.*compose.*\.ya?ml$)' -or $ext -in @('.ps1','.sh','.cmd','.bat','.psd1','.csproj','.fsproj','.vbproj')
   if($interesting){
    if($f.Length -gt 1048576){$warnings += "Content inspection skipped (over 1 MiB): $rel"}
    else{try{
     $content=Get-Content -LiteralPath $f.FullName -Raw -ErrorAction Stop
     if($null -eq $content){$content=''}
     $lineNo=0
     foreach($line in ($content -split '\r?\n')){
      $lineNo++
      if($line -match '^\s*FROM\s+(?:--platform=\S+\s+)?(?:[\w.-]+/)*(python|node|openjdk|eclipse-temurin|golang|rust|mcr\.microsoft\.com/dotnet/sdk):([^\s@]+)'){
       $runtime.Add([pscustomobject]@{Runtime=$Matches[1];Version=$Matches[2];Basis='Container image tag (inferred)';Path=$rel;Line=$lineNo})
      }
      if($line -match '^\s*(requires-python|python_requires|python)\s*=\s*["'']([^"'']+)'){
       $runtime.Add([pscustomobject]@{Runtime='Python';Version=$Matches[2];Basis='Declared setting; verify scope';Path=$rel;Line=$lineNo})
      }
      if($line -match '<TargetFrameworks?>([^<]+)' -or $line -match '<java.version>([^<]+)'){
       $runtime.Add([pscustomobject]@{Runtime='Build target';Version=$Matches[1];Basis='Declared project target';Path=$rel;Line=$lineNo})
      }
      if($line -match '(?i)\b(pip3?\s+install|npm\s+(?:ci|install)|yarn\s+install|pnpm\s+install|apt(?:-get)?\s+install|apk\s+add|dnf\s+install|yum\s+install|curl|wget|Invoke-WebRequest|Invoke-RestMethod|Install-Module|dotnet\s+restore|git\s+clone)\b'){
       $commands.Add([pscustomobject]@{Path=$rel;Line=$lineNo;Indicator=$Matches[1];Review='Inspect command and continuation lines; verify provenance and scan coverage'})
      }
     }
     if($f.Name -eq 'package.json'){try{$j=ConvertFrom-Json -InputObject $content;foreach($key in @('node','npm','yarn','pnpm')){if($j.engines -and $j.engines.$key){$runtime.Add([pscustomobject]@{Runtime=$key;Version=[string]$j.engines.$key;Basis='Declared engines requirement';Path=$rel;Line=''})}}}catch{$warnings += "Invalid package.json: $rel"}}
     if($f.Name -in @('.python-version','.nvmrc','.node-version','runtime.txt','.tool-versions','global.json')){$runtime.Add([pscustomobject]@{Runtime=$f.Name;Version=($content.Trim() | Select-Object -First 1);Basis='Runtime configuration; verify scope';Path=$rel;Line=''})}
     if($f.Name -match '^(LICENSE|COPYING|NOTICE)'){
      $id='Unknown / manual review';$flag='Confirm scope and obligations'
      if($content -match '(?i)Attribution.NonCommercial.ShareAlike|CC BY-NC-SA|creativecommons.org/licenses/by-nc-sa'){$id='Possible CC BY-NC-SA';$flag='Review noncommercial and share-alike terms'}
      elseif($content -match 'GNU AFFERO GENERAL PUBLIC LICENSE'){$id='Possible AGPL';$flag='Review network copyleft obligations'}
      elseif($content -match 'GNU GENERAL PUBLIC LICENSE'){$id='Possible GPL';$flag='Review copyleft obligations'}
      elseif($content -match 'Apache License\s+Version 2\.0'){$id='Possible Apache-2.0'}
      elseif($content -match 'Permission is hereby granted, free of charge'){$id='Possible MIT'}
      $licenses.Add([pscustomobject]@{Path=$rel;Candidate=$id;Review=$flag})
     }
    }catch{$warnings += "Content inspection failed: $rel"}}
   }
   foreach($r in $rules){if($f.Name -match $r[0]){
    $hint=''; if($f.Length -le 262144 -and ($r[1] -in @('Container configuration','Runtime configuration','Python project','JavaScript / npm ecosystem','NuGet','Maven','Gradle'))){
     try {$lines=Get-Content -LiteralPath $f.FullName -TotalCount 500; $hint=($lines | Where-Object {$_ -match '^\s*FROM\s|requires-python|python_requires|TargetFramework|"engines"|"node"\s*:|java.version|sourceCompatibility|"sdk"|^\s*python\s*='} | Select-Object -First 8) -join ' | '; if($r[1] -eq 'Runtime configuration'){$hint=($lines|Select-Object -First 8)-join ' | '}}catch{$warnings += "Cannot read: $rel"}
    }
    $rows.Add([pscustomobject]@{Path=$rel;Category=$r[1];Recommendation=$r[2];Evidence=$hint})
   }}
   if($rel -match '(^|[\\/])(vendor|third.party|node_modules|site-packages|external|libs)([\\/]|$)'){$rows.Add([pscustomobject]@{Path=$rel;Category='Potential bundled dependency';Recommendation='Review provenance and unmanaged components';Evidence=''})}
  }
 }
 [pscustomobject]@{Rows=$rows;Runtimes=$runtime;Commands=$commands;Licenses=$licenses;Languages=(($langs.GetEnumerator()|Sort-Object Name|ForEach-Object {"$($_.Name): $($_.Value)"}) -join ', ');Count=$count;Warnings=$warnings}
}

'@
  $body=@'
  $git=Get-Command git.exe -ErrorAction SilentlyContinue;$commit='Unknown';$root=$null
  if($inputPath -match '^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/?$'){
   if(!$git){throw 'Git for Windows is required for remote repositories.'}
   if($revision -and ($revision -notmatch '^[A-Za-z0-9][A-Za-z0-9._/-]*$' -or $revision.Contains('..'))){throw 'Invalid revision.'}
   $root=$workspace
   $progressState.Stage='Downloading repository...'
   & $git.Source -c core.longpaths=true -c core.hooksPath=NUL -c protocol.file.allow=never -c submodule.recurse=false clone --quiet --no-checkout -- $inputPath $root 2> (Join-Path $env:TEMP 'ISO-Git-diagnostic.log') | Out-Null
   if($LASTEXITCODE -ne 0){throw 'Git clone failed. Check URL, connectivity and Git configuration.'}
   $target='HEAD';if($revision){$target=$revision; $old=$ErrorActionPreference;try{$ErrorActionPreference='Continue'; & $git.Source -C $root rev-parse --verify "origin/$revision" 2>$null | Out-Null;if($LASTEXITCODE -eq 0){$target="origin/$revision"}}finally{$ErrorActionPreference=$old}}
   $commit=(& $git.Source -C $root rev-parse --verify "$target^{commit}" 2>$null | Out-String).Trim()
   if($LASTEXITCODE -ne 0 -or $commit -notmatch '^[a-fA-F0-9]{40}$'){throw 'Unable to resolve requested revision.'}
   $target=$commit
   $progressState.Stage='Checking out resolved revision...'
   & $git.Source -C $root -c core.longpaths=true -c core.hooksPath=NUL -c submodule.recurse=false -c filter.lfs.smudge= -c filter.lfs.process= -c filter.lfs.required=false checkout --quiet --detach $target 2> (Join-Path $env:TEMP 'ISO-Git-diagnostic.log') | Out-Null
   if($LASTEXITCODE -ne 0){throw 'Revision checkout failed.'}
  }else{throw 'Enter a GitHub HTTPS repository URL (https://github.com/owner/repository). Local folders are not supported.'}
  $root=[IO.Path]::GetFullPath($root).TrimEnd('\'); if($root -match '^[A-Za-z]:$'){throw 'Select a repository folder, not a drive root.'}; if((Get-Item -LiteralPath $root).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Repository root must not be a symbolic link or junction.'}
  if($git -and (Test-Path -LiteralPath (Join-Path $root '.git'))){$commit=(& $git.Source -C $root rev-parse HEAD 2>$null | Out-String).Trim()}
  $progressState.Stage='Identifying dependency files...'; $result=Discover $root

  [pscustomobject]@{Root=$root;Commit=$commit;Result=$result}

'@
  $workspace=Join-Path ([IO.Path]::GetTempPath()) ('isa-'+[guid]::NewGuid().ToString('N').Substring(0,16))
  if(Test-Path -LiteralPath $workspace){throw 'Workspace collision.'}
  $script:ownedRoots.Add($workspace)
  $code='param($inputPath,$revision,$progressState,$workspace)'+"`n"+'$ErrorActionPreference="Stop"'+"`n"+$defs+"`n"+$body
  [void]$ps.AddScript($code).AddArgument($inputPath).AddArgument($revision).AddArgument($script:progressState).AddArgument($workspace)
  $priorPrompt=$env:GIT_TERMINAL_PROMPT;$env:GIT_TERMINAL_PROMPT='0'
  try{
   $async=$ps.BeginInvoke()
   while(!$async.IsCompleted){[Windows.Forms.Application]::DoEvents();[Threading.Thread]::Sleep(30)}
   $output=@($ps.EndInvoke($async));if($output.Count -ne 1 -or !$output[0].Result){throw 'Discovery worker did not return a valid assessment.'};return $output[0]
  }finally{$env:GIT_TERMINAL_PROMPT=$priorPrompt}
 }finally{$ps.Dispose()}
}

function Stop-ScanAnimation {$spinnerTimer.Stop();$spinner.Visible=$false;$activity.Visible=$false}
function Reset-ScanPresentation {
 Stop-ScanAnimation;$script:spinnerAngle=0;$spinLabel.Text='Ready';$scanStatus.Text='Not performed';$script:started=$null;$script:lastActivity=$null;$script:cancelled=$false;$script:activeMethod=$null;$script:activeManifest=$null;$script:stdout=$null;$script:stderr=$null;$logButton.Enabled=$false
}
$spinLabel=New-Object Windows.Forms.Label;$spinLabel.AutoSize=$true;$spinLabel.Text='Ready';$spinLabel.Visible=$false;$scanBar.Controls.Add($spinLabel)
function Handle-AgentVersionGate {
 if($script:versionGateHandled -or !$script:scanProcess -or !$script:logFolder){return}
 $requestPath=Join-Path $script:logFolder 'agent-version-request.json'
 if(!(Test-Path -LiteralPath $requestPath -PathType Leaf)){return}
 $script:versionGateHandled=$true
 $allow=$false;$ack='';$decision='Blocked - invalid version request';$detected='';$request=$null
 try{
  $request=Get-Content -LiteralPath $requestPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
  if([string]$request.RequestId -notmatch '^[a-f0-9]{32}$'){throw 'Invalid agent version request.'}
  $detected=[string]$request.Detected
  $policy=$script:activeVersionPolicy
  $decision=Get-AgentVersionPolicyDecision $detected $policy.Reference $policy.Blocked
  if($decision -eq 'Reference match'){$allow=$true}
  elseif($decision -like 'Acknowledgement required*'){
   if($script:cancelled -or $script:scanProcess.HasExited){$decision='Blocked - scan cancelled or worker ended'}
   else{
    $timer.Stop()
    try{
     $agentVersionStatus.Text="Detected version: $detected | $decision"
     $status.Text="Waiting for acknowledgement: agent $detected (reference $($policy.Reference))"
     $msg="Detected Veracode agent: $detected`r`nVersion reference: $($policy.Reference)`r`n`r`nThis version differs from the reference. Its scanning and result parsing have not been regression-validated against this utility. Check Veracode release notes and departmental authorization before proceeding.`r`n`r`nContinue this scan only?"
     $choice=[Windows.Forms.MessageBox]::Show($form,$msg,'SCA agent version differs from reference',[Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Warning,[Windows.Forms.MessageBoxDefaultButton]::Button2)
     if($choice -eq [Windows.Forms.DialogResult]::Yes -and !$script:cancelled -and !$script:scanProcess.HasExited){$allow=$true;$ack=[DateTimeOffset]::Now.ToString('o');$decision='Different version - operator acknowledged'}
     else{$decision='Blocked - different version not authorized'}
    }finally{$timer.Start()}
   }
  }
  if($allow -and ($script:cancelled -or $script:scanProcess.HasExited)){$allow=$false;$decision='Blocked - worker ended or cancelled before authorization'}
  $script:agentGateEvidence=[pscustomobject]@{Reference=$policy.Reference;ReferenceSource=$policy.Source;Detected=$(if($detected){$detected}else{'Unavailable'});Decision=$decision;AcknowledgedAt=$ack;Allowed=$allow;ReportedEngine='Not yet reported';ReportVerification='Not yet verified'}
  Write-AgentGateJson (Join-Path $script:logFolder 'agent-version-decision.json') ([ordered]@{RequestId=$request.RequestId;Detected=$detected;Allow=[bool]$allow;Decision=$decision;AcknowledgedAt=$ack})
 }catch{
  $decision='Blocked - version decision could not be delivered'
  $script:agentGateEvidence=[pscustomobject]@{Reference=$script:activeVersionPolicy.Reference;ReferenceSource=$script:activeVersionPolicy.Source;Detected='Unavailable';Decision=$decision;AcknowledgedAt='';Allowed=$false;ReportedEngine='Not reported';ReportVerification='Not verified'}
  Write-AppFault 'Agent version authorization' $_
 }
 $agentVersionStatus.Text="Detected version: $($script:agentGateEvidence.Detected) | $($script:agentGateEvidence.Decision)"
}
function Get-AgentGateReportMetrics($Evidence){
 @(
 [pscustomobject]@{Metric='SCA agent version reference';Value=$Evidence.Reference}
 [pscustomobject]@{Metric='Detected SCA agent version';Value=$Evidence.Detected}
 [pscustomobject]@{Metric='Agent version decision';Value=$Evidence.Decision}
 [pscustomobject]@{Metric='Reported scan engine version';Value=$Evidence.ReportedEngine}
 [pscustomobject]@{Metric='Agent version acknowledgement';Value=$(if($Evidence.AcknowledgedAt){$Evidence.AcknowledgedAt}else{'Not required or not granted'})}
 [pscustomobject]@{Metric='Reported engine version check';Value=$Evidence.ReportVerification}
 )
}
$timer=New-Object Windows.Forms.Timer;$timer.Interval=750
$timer.Add_Tick({
 if($script:appClosing -or !$script:scanProcess){$timer.Stop();return}
 if($script:cancelProcess){
  if(!$script:cancelProcess.HasExited){return}
  $killCode=$script:cancelProcess.ExitCode;$script:cancelProcess.Dispose();$script:cancelProcess=$null
  if($killCode -ne 0 -and !$script:scanProcess.HasExited){$script:cancelled=$false;$cancelScan.Enabled=$true;$scanStatus.Text='Cancellation failed; retry or check VM processes.';$status.Text=$scanStatus.Text;return}
 }
 try{
  if(!$script:cancelled){Handle-AgentVersionGate}
  $out=Read-ScanLog $script:stdout $true;$err=Remove-ProgressXml (Read-ScanLog $script:stderr $true);$live=$out+"`r`n"+$err
  if($live -cne $scanOutput.Text){$script:lastActivity=Get-Date;$scanOutput.Text=$live;$scanOutput.SelectionStart=$scanOutput.TextLength;$scanOutput.ScrollToCaret()}
  $elapsed=[int]((Get-Date)-$script:started).TotalSeconds;$idle=[int]((Get-Date)-$script:lastActivity).TotalSeconds
  $spinLabel.Text=if($script:cancelled){'Cancelling...'}else{"$script:activeMethod in progress..."}
  $phase=if($script:cancelled){'Cancelling'}elseif($idle -ge 15){'Waiting for output (process active)'}else{'Running'}
  $scanStatus.Text="$phase | $script:activeMethod | Elapsed: $([TimeSpan]::FromSeconds($elapsed).ToString()) | Last output: $idle s ago";$status.Text=$scanStatus.Text
  if(!$script:scanProcess.HasExited){return}
 }catch{$scanStatus.Text='Log read error; retrying: '+$_.Exception.Message;$status.Text=$scanStatus.Text;return}
 $timer.Stop();Stop-ScanAnimation;$spinLabel.Text='Processing results';$status.Text='Processing scan results...';$code=$null;$parsed=$null;$state='Results processing failed; inspect logs'
 try{
  $script:scanProcess.WaitForExit();try{$code=$script:scanProcess.ExitCode}catch{}
  $out=Read-ScanLog $script:stdout $false;$err=Read-ScanLog $script:stderr $false
  $parsed=Parse-SCA $out $err $code $script:cancelled;$state=$parsed.Status;$script:reportUrl=$parsed.Url;$openReport.Enabled=[bool]$parsed.Url
  # A failed or declined check never becomes a successful assessment. The worker records only non-secret version metadata.
  $reportedVersion=Get-ReportedScanEngine $parsed.Metrics
  if(!$script:agentGateEvidence){
   $script:agentGateEvidence=[pscustomobject]@{Reference=$script:activeVersionPolicy.Reference;ReferenceSource=$script:activeVersionPolicy.Source;Detected='Unavailable';Decision='Blocked - version check did not complete';AcknowledgedAt='';Allowed=$false;ReportedEngine='Not reported';ReportVerification='Not verified'}
  }
  $gate=$script:agentGateEvidence
  $gate.ReportedEngine=if($reportedVersion){$reportedVersion}else{'Not reported'}
  # The exact authorization marker must originate before scan output; if absent, fail closed.
  $gateMarker=$false
  if($gate.Allowed -and $gate.Detected -match '^(?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5})\.(?:0|[1-9][0-9]{0,5})$'){$gateMarker=($out -match ('(?m)^Agent version authorization granted: '+[regex]::Escape($gate.Detected)+'\s*$'))}
  $versionCheck=Get-AgentReportVersionCheck $gate.Allowed $gateMarker $gate.Detected $reportedVersion $parsed.Received
  $versionFailure=$versionCheck.Failed;$gate.ReportVerification=$versionCheck.Verification
  $script:sections['SCA agent version validation']=@($gate)
  $agentVersionStatus.Text="Detected version: $($gate.Detected) | $($gate.Decision) | $($gate.ReportVerification)"
  $versionMetrics=@(Get-AgentGateReportMetrics $gate)
  if($versionFailure -and !$script:cancelled){
   $state='Assessment not completed - No security conclusion'
   $guidance='SCA agent version validation did not authorize or confirm the actual scan engine. '+$gate.Decision+'. '+$gate.ReportVerification+'. Review the diagnostic logs and ask ISO to confirm the agent version before retrying.'
   $script:reportUrl='';$openReport.Enabled=$false
   $metrics=@([pscustomobject]@{Metric='Assessment status';Value=$state})+@($versionMetrics)+@([pscustomobject]@{Metric='Total Libraries';Value='Not established - assessment incomplete'},[pscustomobject]@{Metric='Assessment limitations / warnings';Value=$guidance})
   if($script:sbom){$metrics+=@([pscustomobject]@{Metric='Submitted inventory entries';Value=$script:result.Count},[pscustomobject]@{Metric='Original SBOM SHA-256';Value=$script:sbom.Hash})}
   $sections['SCA summary']=$metrics
   $sections['SCA vulnerabilities']=@();$sections['SCA outdated libraries']=@();$sections['SCA collectors']=@();$sections['SCA warnings']=@([pscustomobject]@{Message=$guidance})+@($parsed.Warnings)
   $sections['Post-scan guidance']=@([pscustomobject]@{Status=$state;Guidance=$guidance})
   if($script:sbom){$sections['SBOM Components']=@(foreach($o in @(Get-SbomRows $script:sbom.Document $script:sbom.Format)){[pscustomobject]@{Name=$o.Name;Version=$o.Version;PURL=$o.PURL;License=$o.License;Status='Declared inventory only; assessment incomplete'}})}
   if($script:sbom){$sections['SBOM evidence']=@([pscustomobject]@{Method=$script:activeMethod;OriginalSHA256=$script:sbom.Hash;Format=$script:sbom.Format;Version=$script:sbom.Version;ScanID='Not established';ReportUrl='';Status=$state;Logs=$script:logFolder})}
   $sections['Assessment plan']=@(Get-Plan $script:result);foreach($row in $sections['Assessment plan']){$row.Status=$state}
   foreach($key in @('SCA summary','SCA vulnerabilities','SCA outdated libraries','SCA collectors','SCA warnings','Assessment plan','SBOM Components')){if($sections.Contains($key)){Set-Grid $key $sections[$key]}}
   $script:warningText=$guidance;$views['Warnings'].Text=$guidance;$resultBrief.Text="$state`r`n$guidance";$resultStatus.Text=$state;$resultTabs.SelectedIndex=0;$tabs.SelectedTab=$resultsPage
   return
  }
  if($gate.Decision -eq 'Different version - operator acknowledged'){
   $parsed.Warnings=@($parsed.Warnings)+@([pscustomobject]@{Message='WARNING: SCA agent differs from version reference. Operator acknowledged; regression validation remains pending.'})
   if($state -like 'Completed*'){$state='Completed with warnings'}
  }
  if($script:activeMethod -eq 'SBOM SCA (Quick Scan)'){
   $evaluation=Get-AgentSbomAssessment $parsed $out $err $code $script:cancelled
   $state=$evaluation.Status
   if($gate.Decision -eq 'Different version - operator acknowledged'){$evaluation.Guidance+=' Agent differs from the version reference; operator acknowledged and regression validation remains pending.'}
   $findings=@(Get-AgentSbomFindings $parsed $out)
   $reportedCounts=@($parsed.Metrics|Where-Object {$_.Metric -match '^(Critical|High|Medium|Low) Risk Vulnerabilities$'})
   $reportedTotal=0;$countsVerified=($reportedCounts.Count -eq 4 -and @($reportedCounts|Select-Object -ExpandProperty Metric -Unique).Count -eq 4)
   foreach($m in $reportedCounts){$n=0;if([int]::TryParse(([string]$m.Value).Replace(',',''),[ref]$n) -and $n -ge 0){$reportedTotal+=$n}else{$countsVerified=$false}}
   if($state -like 'Completed*' -and (!$countsVerified -or ($reportedTotal -gt 0 -and !$findings.Count))){
    $state='Completed with warnings - coverage unverified';$evaluation.Guidance+=' Vulnerability detail or aggregate severity metrics are incomplete; consult the full Veracode report and raw scan evidence.'
   }elseif($state -like 'Completed*' -and $reportedTotal -ne $findings.Count){
    $state='Completed with warnings - coverage unverified';$evaluation.Guidance+=' Printed vulnerability rows and aggregate counts differ; do not infer missing CVEs or matching coverage from the numerical difference.'
   }
   $original=@(Get-SbomRows $script:sbom.Document $script:sbom.Format)
   $components=@(foreach($o in $original){[pscustomobject]@{Name=$o.Name;Version=$o.Version;VersionSpecificity=(Get-SbomVersionSpecificity $o.Version);VersionInterpretation=(Get-SbomVersionInterpretation $o.Version $o.PURL);PURL=$o.PURL;License=$o.License;Status='Declared inventory; component matching unverified'}})
   $scopeWarning='Inventory count may include the root, duplicates or unsupported entries. Identified library totals are aggregate counts only; no coverage percentage or unmatched-package count is inferred. No vulnerable method analysis.';if($state -like 'Completed*' -and $script:reportUrl){$scopeWarning+=' Review the online report for component-level evidence.'}else{$scopeWarning+=' Review scan logs and SBOM quality recommendations; request corrected evidence if needed.'}
   $metrics=@([pscustomobject]@{Metric='Assessment status';Value=$state},[pscustomobject]@{Metric='Submitted inventory entries';Value=$original.Count},[pscustomobject]@{Metric='Original SBOM SHA-256';Value=$script:sbom.Hash},[pscustomobject]@{Metric='Assessment limitations / warnings';Value=$evaluation.Guidance+' '+$scopeWarning})
   if($state -like 'Completed*'){
    $metrics+=@($parsed.Metrics|Where-Object {$_.Metric -notin @('With Vulnerable Methods','Vulnerable Method Analysis')})
    $metrics+=[pscustomobject]@{Metric='Vulnerable Method Analysis';Value='Not performed (SBOM Quick Scan)'}
    if($countsVerified){$metrics+=[pscustomobject]@{Metric='Reported total vulnerabilities (sum of severity counts)';Value=$reportedTotal}}
    $metrics+=[pscustomobject]@{Metric='Parsed vulnerability evidence rows';Value=$findings.Count}
   }
   else{$metrics+=[pscustomobject]@{Metric='Total Libraries';Value='Not established - assessment incomplete'}}
   $sections['SCA summary']=@($metrics)+@($versionMetrics)
   $sections['SCA vulnerabilities']=@(if($state -like 'Completed*'){$findings})
   $sections['SCA outdated libraries']=@(if($state -like 'Completed*'){$parsed.Issues|Where-Object Type -eq 'Outdated Library'})
   $sections['SCA collectors']=@($parsed.Collectors)
   $sections['SCA warnings']=@([pscustomobject]@{Message=$evaluation.Guidance})+@($parsed.Warnings)
   $sections['SBOM Components']=$components
   $sections['SBOM evidence']=@([pscustomobject]@{Method=$script:activeMethod;OriginalSHA256=$script:sbom.Hash;Format=$script:sbom.Format;Version=$script:sbom.Version;ScanID=$parsed.ScanID;ReportUrl=$parsed.Url;Status=$state;Logs=$script:logFolder})
   $sections['Post-scan guidance']=@([pscustomobject]@{Status=$state;Guidance=$evaluation.Guidance+' '+$scopeWarning})
   $sections['Assessment plan']=@(Get-Plan $script:result);foreach($row in $sections['Assessment plan']){$row.Status=$state}
   foreach($key in @('SCA summary','SCA vulnerabilities','SCA outdated libraries','SCA collectors','SCA warnings','SBOM Components','Assessment plan')){Set-Grid $key $sections[$key]}
   $script:warningText=$evaluation.Guidance+' '+$scopeWarning;$views['Warnings'].Text=$script:warningText
   $resultBrief.Text="$state`r`n$script:warningText";$resultStatus.Text=$state;$resultTabs.SelectedIndex=0;$tabs.SelectedTab=$resultsPage
   return
  }
  $sections['SCA summary']=@($parsed.Metrics)+@($versionMetrics);$sections['SCA vulnerabilities']=@($parsed.Issues|Where-Object Type -eq 'Vulnerability');$sections['SCA outdated libraries']=@($parsed.Issues|Where-Object Type -eq 'Outdated Library');$sections['SCA collectors']=@($parsed.Collectors);$sections['SCA warnings']=@($parsed.Warnings)
  foreach($key in @('SCA summary','SCA vulnerabilities','SCA outdated libraries','SCA collectors','SCA warnings')){Set-Grid $key $sections[$key]}
  $sections['Assessment plan']=@(Get-Plan $script:result)
  $pmText=(@($parsed.Metrics|Where-Object Metric -eq 'Package Manager(s)'|ForEach-Object Value) -join ', ')
  foreach($row in $sections['Assessment plan']){
   $pattern=switch($row.Activity){'Python dependencies'{'PIP|Python'} 'JavaScript dependencies'{'NPM|Yarn|pnpm'} '.NET dependencies'{'NuGet|dotnet'} 'Java dependencies'{'Maven|Gradle'} 'Other managed dependencies'{'Go|Cargo|Composer|Bundler'} default{''}}
   if(!$pattern -and $row.Activity -ne 'Licensing'){continue}
   if($script:cancelled){$row.Status='Scan cancelled; assessment incomplete';continue}
   if(!$parsed.Received -or $code -ne 0){$row.Status='Scan failed or incomplete; review diagnostics';continue}
   if($row.Activity -eq 'Licensing'){$row.Status='SCA results received; manual scope review required';continue}
   $evidence=@($parsed.Collectors|Where-Object {$_.Collector -match $pattern})
   if($evidence.Count -or $pmText -match $pattern){
    if(@($evidence|Where-Object Status -match 'fallback').Count){$row.Status='Completed with warnings; fallback collection used; coverage unverified'}
    elseif($state -eq 'Completed with warnings'){$row.Status="$script:activeMethod completed with warnings; coverage unverified"}
    else{$row.Status="$script:activeMethod completed; coverage unverified"}
   }else{$row.Status='Scan completed; ecosystem collection not confirmed'}
  }
  Set-Grid 'Assessment plan' $sections['Assessment plan'];$resultStatus.Text="$state | Scan ID: $($parsed.ScanID)";$tabs.SelectedTab=$resultsPage
  $brief=@("Requested method: $script:activeMethod", "Scope policy: $script:activePolicy", $script:activeScopeNote, "Exit code: $code",'');$brief+=@($versionMetrics|ForEach-Object {$_.Metric+': '+$_.Value});foreach($m in $parsed.Metrics){if($m.Metric -in @('Package Manager(s)','Total Libraries','Direct Libraries','Transitive Libraries','Vulnerable Libraries','With Vulnerable Methods','Vulnerable Method Analysis','Analysis time')){$brief+="$($m.Metric): $($m.Value)"}}
  if($script:activeNpmScope){$brief+="Requested npm/Yarn scope: $script:activeNpmScope (coverage unverified)"};if($script:activeGenericScope){$brief+="Requested generic scope: $script:activeGenericScope"};$brief+=@('','SOFTWARE PACKAGE CHECKS');foreach($c in $parsed.Collectors){$brief+="$($c.Collector): $($c.Status)"}
  $reported=@($parsed.Collectors|ForEach-Object {$_.Collector})
  $pm=@($parsed.Metrics|Where-Object Metric -eq 'Package Manager(s)'|ForEach-Object Value) -join ', '
  $gaps=@();$sharedJs=@()
  foreach($option in @(Get-CollectionOptions $script:result)){
   $aliases=switch($option.Collector){'Bundler'{@('Gem','Bundler','Ruby')};'Go modules'{@('Go','Go modules')};'Cargo'{@('Cargo','Rust')};default{@($option.Collector)}}
   if(!@($reported|Where-Object {$_ -in $aliases}).Count -and !@(($pm -split '[,;\s]+')|Where-Object {$_ -in $aliases}).Count){
    if($option.Collector -in @('npm','Yarn') -and ($pm -match '(?i)\b(npm|yarn)\b' -or @($reported|Where-Object {$_ -match '(?i)\b(npm|yarn)\b'}).Count)){
     $sharedJs+=$option.Collector
    }else{$gaps+=$option.Collector}
   }
  }
  if($gaps.Count){$brief+=@('','SOFTWARE THAT MAY NOT HAVE BEEN ASSESSED',('No assessment results reported for: '+($gaps -join ', ')+'. Check whether these packages apply and review the results in Veracode.'))}
  if($sharedJs.Count){$brief+=@('','JAVASCRIPT COVERAGE REVIEW',('No separate collector reported for: '+($sharedJs -join ', ')+'. npm and Yarn share an ecosystem; review lockfiles, test fixtures and distinct application roots in Veracode. Coverage remains unverified.'))}
  $brief+=@('','NEXT STEPS')
  $diagnostic=$null
  if($code -ne 0 -and !$script:cancelled){
   $combined=$out+"`n"+$err
   if($combined -match 'UnicodeDecodeError'){$diagnostic='Python dependency file decoding failed. UTF-8 mode is already enabled for this scan. Verify file encoding and selected manifest; do not modify original source or install tools solely for this error.'}
   elseif($combined -match '(?i)ResolutionImpossible|conflicting dependencies'){$diagnostic='Dependency resolution conflict reported. Review incompatible constraints and selected manifest; do not automatically upgrade dependencies.'}
   elseif($combined -match '(?i)No matching distribution found|Could not find a version that satisfies'){$diagnostic='Package distribution unavailable or incompatible. Verify package index access, Python version, platform and dependency constraints.'}
   elseif($combined -match '(?i)CERTIFICATE_VERIFY_FAILED|certificate verify failed'){$diagnostic='Certificate verification failure reported. Verify approved trust configuration and network access; do not bypass TLS.'}
   elseif($combined -match '(?i)Unable to collect Git metadata|is not in a git repo'){$diagnostic='Agent could not collect Git metadata. Verify approved Git is on PATH and the temporary SBOM repository was initialized; reimport SBOM and inspect logs.'}
   elseif(!$debugBox.Checked){$diagnostic='Failure cause not established. Retry with Debug mode in an approved isolated environment and inspect logs.'}
   else{$diagnostic='Failure cause not established by known diagnostic rules. Inspect the full diagnostic logs.'}
   $brief+=$diagnostic
  }elseif($state -eq 'Assessment incomplete - No dependencies collected'){$brief+='No library dependencies were collected. Review requested npm/Yarn scope, supported manifests and collector limitations. Consider Full SCA in an approved isolated environment.'}
  elseif($parsed.Received -and $code -eq 0 -and !$script:cancelled -and !$parsed.Warnings.Count){$brief+='No additional installation indicated by execution diagnostics alone. Verify inventory and dependency graph in Veracode before deciding.'}
  else{$brief+='Review diagnostics and collector gaps before deciding whether additional software is necessary.'}
  if($script:activeMethod -eq 'Repository SCA (Full Scan)' -and !$script:cancelled){
   $combined=$out+"`n"+$err
   $issues=@()
   foreach($rule in @(
    @('(?i)unsupported class file major version|invalid target release|release version \d+ not supported|requires Java \d+','Installed Java may be incompatible.','Review Java version evidence and ask technical support to configure JAVA_HOME and PATH.'),
    @('(?i)command not found|is not recognized as an internal or external command|executable file not found','Required software may be missing or not configured.','Review Scan Readiness and ask technical support to install or configure approved compatible software.'),
    @('(?i)401 Unauthorized|403 Forbidden|authentication required|access denied','Access to a required resource may have been denied.','Ask the software requestor or technical support for authorized access or dependency evidence.'),
    @('(?i)Could not resolve dependencies|Could not find artifact|No matching distribution found|Could not find a version that satisfies|ResolutionImpossible|unable to resolve dependency|ERESOLVE','Required software packages may not have been retrieved or resolved.','Ask the software requestor for compatible package versions, registry access or a complete SBOM.'),
    @('(?i)CERTIFICATE_VERIFY_FAILED|certificate verify failed|PKIX path building failed','A secure connection could not be verified.','Ask technical support to review approved network and certificate settings. Never disable certificate checks.'),
    @('(?i)ENOTFOUND|ETIMEDOUT|connection timed out|could not resolve host','A network connection may have failed.','Ask technical support to check approved network and package registry access.'),
    @('(?i)BUILD FAILURE|BUILD FAILED|compilation failed','The software could not be prepared for scanning.','Ask the software requestor or maintainer for build requirements; do not repair third-party source code.')
   )){if($combined -match $rule[0]){$issues+=($rule[1]+' '+$rule[2])}}
   if($code -ne 0 -or !$parsed.Received -or $gaps.Count -or $parsed.Warnings.Count -or $issues.Count -or $state -match 'incomplete|failed'){
    $brief+=@('','FULL SCA - WHAT SHOULD I DO?')
    if($issues.Count){$brief+=$issues}else{$brief+='The cause is unknown or not all software checks could be confirmed. Ask technical support to review the diagnostic logs.'}
    $brief+='Some software packages may not have been assessed. Review the actual inventory in Veracode.'
    $brief+='After correcting an identified issue, refresh Scan Readiness and retry only in an approved isolated environment.'
     $brief+='If unresolved, ask the software requestor for a version-specific Software Bill of Materials (SBOM) or existing SCA report.'
    $brief+=(Get-QuickAlternativeGuidance @(Get-CollectionOptions $script:result))
    $brief+='Export HTML, review it for sensitive information before sharing, and document remaining assessment limitations. Do not treat missing results as absence of vulnerabilities.'
   }
  }
  if($parsed.Warnings.Count){$brief+=@('','DIAGNOSTICS',("$($parsed.Warnings.Count) diagnostic entries. Open diagnostic logs for full details."));foreach($w in $parsed.Warnings){if($w.Message -match '^WARNING: Veracode PowerShell bootstrap integrity'){$brief+=$w.Message}}}
  $resultBrief.Text=$brief -join "`r`n"
  $sections['Post-scan guidance']=@([pscustomobject]@{Status=$state;Guidance=$resultBrief.Text})
 }catch{
  $state='Results processing failed; inspect logs'
  if($script:activeMethod -eq 'SBOM SCA (Quick Scan)'){
   $state='Assessment not completed - result processing failed; no security conclusion'
   foreach($key in @('SCA summary','SCA vulnerabilities','SCA outdated libraries','SBOM Components','SBOM evidence')){[void]$script:sections.Remove($key);if($grids.ContainsKey($key)){try{Set-Grid $key @()}catch{}}}
   $script:sections['SCA summary']=@([pscustomobject]@{Metric='Assessment status';Value=$state})
   $script:sections['Post-scan guidance']=@([pscustomobject]@{Status=$state;Guidance='Review the retained scan logs. No security conclusion can be established.'})
   try{Set-Grid 'SCA summary' $script:sections['SCA summary']}catch{}
   $script:warningText=$state;$views['Warnings'].Text=$state
  }
  $resultStatus.Text=if($script:activeMethod -eq 'SBOM SCA (Quick Scan)'){$state}else{$state+': '+$_.Exception.Message}
 }
 finally{
  if($script:cancelled){$state=if($script:activeMethod -eq 'SBOM SCA (Quick Scan)'){'Assessment not completed - cancelled locally; no security conclusion'}else{'Cancelled locally - partial results; cloud analysis may continue'};$resultStatus.Text=$state;$resultBrief.AppendText("`r`n$state")}
  $script:scanRecords+= [pscustomobject]@{Time=(Get-Date -Format o);RepositoryUrl=$script:assessmentInput;RequestedRevision=$(if($script:activeMethod -eq 'SBOM SCA (Quick Scan)'){'Not applicable'}elseif($script:assessmentRevision){$script:assessmentRevision}else{'Default branch'});ResolvedCommit=$script:assessmentCommit;ScanID=$(if($parsed){$parsed.ScanID}else{''});Scope=$script:scanRoot;PythonRequirements=$script:activeManifest;Method=$script:activeMethod;FullSCAAuthorization=$(if($script:activeMethod -eq 'Repository SCA (Full Scan)'){'Yes - user acknowledged'}else{'Not applicable'});FullSCAAuthorizationTime=$script:fullAuthorizationTime;RequestedNpmYarnScope=$script:activeNpmScope;ScopePolicy=$script:activePolicy;RequestedGenericScope=$script:activeGenericScope;ScopeNote=$script:activeScopeNote;ExitCode=$(if($null -eq $code){'Unknown'}else{$code});Status=$state;ElapsedSeconds=$elapsed;ReportUrl=$script:reportUrl;AgentVersionReference=$(if($script:agentGateEvidence){$script:agentGateEvidence.Reference}else{'Not established'});DetectedAgentVersion=$(if($script:agentGateEvidence){$script:agentGateEvidence.Detected}else{'Unavailable'});AgentVersionDecision=$(if($script:agentGateEvidence){$script:agentGateEvidence.Decision}else{'Not established'});AgentVersionAcknowledgedAt=$(if($script:agentGateEvidence){$script:agentGateEvidence.AcknowledgedAt}else{''});ReportedAgentVersion=$(if($script:agentGateEvidence){$script:agentGateEvidence.ReportedEngine}else{'Not reported'});AgentReportVerification=$(if($script:agentGateEvidence){$script:agentGateEvidence.ReportVerification}else{'Not verified'});Diagnostics=$(if($script:activeMethod -eq 'SBOM SCA (Quick Scan)'){'Input SHA-256: '+$script:sbom.Hash+'; '+$state+'; review collector evidence.'}else{'Coverage unverified; review collector evidence.'});LogFolder=$script:logFolder}
  $scanStatus.Text="$state | $elapsed seconds";$status.Text=$scanStatus.Text;$scanOutput.AppendText("`r`nLogs: $script:logFolder");$script:scanProcess.Dispose();$script:scanProcess=$null;Update-ScanButtonState;$scanChoice.Enabled=$true;$configPage.Enabled=$true;$cancelScan.Enabled=$false;$run.Enabled=$true;$save.Enabled=$true;Stop-ScanAnimation;$spinLabel.Text='Stopped';$source.ReadOnly=$false;$ref.ReadOnly=$false;$readyButton.Enabled=($scanChoice.SelectedIndex -eq 1 -and $null -ne $script:result);$scopeBox.Enabled=($scanChoice.SelectedIndex -eq 1 -and $scopeBox.Items.Count -gt 1);$debugBox.Enabled=$true
  [void][Windows.Forms.MessageBox]::Show($state,'SCA scan finished')
 }
})
$startScan.Add_Click({
 try{
  if($script:busyOperation){return}
  if(!(Test-CurrentDiscovery)){throw 'Complete repository discovery for the current source and revision first.'};if($script:scanProcess){throw 'A scan is already running.'}
  if($scanChoice.SelectedIndex -eq 2){Invoke-SbomRestScan;return}
  $agentSbom=($scanChoice.SelectedIndex -eq 3)
  if($agentSbom){
   Assert-AgentSbomInput $script:scanRoot $script:sbom.Copy $script:sbom.Hash
   $compat=Get-SbomAgentReadiness $script:sbom.Document $script:sbom.Format
   $notice='Run an agent-based Quick Scan of this single supplied SBOM? Confirm authorized disclosure of dependency evidence to Veracode. No repository clone, application build, Full SCA fallback or SBOM modification will be performed.'
   if($compat.Recommendations.Count){$notice+="`r`n`r`n"+($compat.Recommendations -join "`r`n")}
   if([Windows.Forms.MessageBox]::Show($form,$notice,'Confirm SBOM SCA (Quick Scan)','YesNo','Warning','Button2') -ne 'Yes'){return}
  }
  $script:activeVersionPolicy=Get-AgentVersionPolicy
  Refresh-AgentPolicyLabel
  $agent=Get-ApprovedBootstrap;$token=Get-ScanToken;if([string]::IsNullOrWhiteSpace($token)){throw 'Configure SCA agent token first.'};
  $req='';$script:activeManifest='Automatic repository discovery'
  if($scanChoice.SelectedIndex -eq 1 -and $scopeBox.SelectedIndex -gt 0){
   $relative=[string]$scopeBox.SelectedItem;$req=[IO.Path]::GetFullPath((Join-Path $script:scanRoot $relative))
   if(!$req.StartsWith($script:scanRoot+'\',[StringComparison]::OrdinalIgnoreCase) -or !(Test-Path -LiteralPath $req -PathType Leaf)){throw 'Selected requirements file is missing or outside repository.'}
   $item=Get-Item -LiteralPath $req;while($item -and $item.FullName -ne $script:scanRoot){if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Requirements file path contains a symbolic link or junction.'};if($item -is [IO.FileInfo]){$item=$item.Directory}else{$item=$item.Parent}}
   $script:activeManifest=$relative
  }
  $script:activePolicy=[string]$policyBox.SelectedItem
  $script:activeNpmScope=$null;$script:activeGenericScope=$null
  $collectors=@(if(!$agentSbom){Get-CollectionOptions $script:result | Select-Object -ExpandProperty Collector -Unique})
  $script:activeScopeNote='Collector defaults; coverage unverified.'
  if($policyBox.SelectedIndex -eq 0){
   if(@($collectors | Where-Object {$_ -in @('npm','Yarn')}).Count){$script:activeNpmScope='all'}
   # Generic scope is only safe for a single recognized ecosystem; never guess for mixed repositories.
   if($collectors.Count -eq 1){
    if($collectors[0] -eq 'Maven' -and $scanChoice.SelectedIndex -eq 1){$script:activeGenericScope='test'}
    elseif($collectors[0] -eq 'NuGet'){$script:activeGenericScope='all'}
   }
   $script:activeScopeNote=if($script:activeGenericScope){'Broader generic scope requested; collector coverage unverified.'}else{'Generic scope left unset: mixed, unsupported or no applicable collector-specific directive; coverage unverified.'}
  }
  $script:activeMethod=if($agentSbom){'SBOM SCA (Quick Scan)'}elseif($scanChoice.SelectedIndex -eq 0){'Repository SCA (Quick Scan)'}else{'Repository SCA (Full Scan)'}
  if($agentSbom){$script:activeManifest='Not applicable - supplied SBOM';$script:activePolicy='Isolated SBOM Quick Scan';$script:activeNpmScope=$null;$script:activeGenericScope=$null;$script:activeScopeNote='Single supplied SBOM; no build, no Full SCA fallback; coverage unverified.'}
  if($scanChoice.SelectedIndex -eq 0){
   if(!@(Get-CollectionOptions $script:result | Where-Object QuickSCA -eq 'Candidate - verify coverage').Count){[void][Windows.Forms.MessageBox]::Show("Quick SCA cannot proceed for this repository.`r`n`r`nRepository discovery did not identify supported dependency files required for Quick SCA.`r`n`r`nDetected collector eligibility:`r`n$((@(Get-CollectionOptions $script:result | ForEach-Object { $_.Collector + ": " + $_.QuickSCA }) -join "`r`n"))`r`n`r`nRecommended next steps:`r`n- Select Full SCA if a supported collector is available.`r`n- Obtain a supported dependency lockfile or SBOM from the software publisher.`r`n- Consider alternative security assessments for unsupported components.`r`n`r`nNo SCA scan was started. Your existing repository discovery results are retained.",'Quick SCA - Scan Requirements Not Met',[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Warning);return}
  }
  $script:fullAuthorizationTime=$null
  if($script:activeMethod -eq 'Repository SCA (Full Scan)'){
   $confirmation=[Windows.Forms.MessageBox]::Show($form,"Full SCA may download and install third-party software packages and run untrusted instructions to prepare or build the software.`r`n`r`nThese activities may expose the assessment environment to malicious software.`r`n`r`nPerform Full SCA only in a department-approved isolated assessment environment.`r`n`r`nDo you authorize these activities and wish to proceed with Full SCA?",'Confirm Full SCA Scan',[Windows.Forms.MessageBoxButtons]::YesNo,[Windows.Forms.MessageBoxIcon]::Warning,[Windows.Forms.MessageBoxDefaultButton]::Button2)
   if($confirmation -ne [Windows.Forms.DialogResult]::Yes){$scanStatus.Text='Full SCA not started: authorization declined.';$status.Text=$scanStatus.Text;return}
   $script:fullAuthorizationTime=[DateTimeOffset]::Now.ToString('o')
  }
  $script:logFolder=Join-Path ([IO.Path]::GetTempPath()) ('ISO-SCA-'+[guid]::NewGuid());[void](New-Item -ItemType Directory -Path $script:logFolder);$script:stdout=Join-Path $script:logFolder 'stdout.log';$script:stderr=Join-Path $script:logFolder 'stderr.log'
  $script:versionGateHandled=$false;$script:agentGateEvidence=$null
  $agentVersionStatus.Text='Detected version: Initializing approved bootstrap and checking agent...'
  [void]$script:sections.Remove('SCA agent version validation')
  # Child receives configuration through its environment, not command arguments.
  $child=@'
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$secret=$env:SRCCLR_API_TOKEN
function SafeLine($x){$t=[string]$x;if($secret){$t=$t.Replace($secret,'[REDACTED]')};$t}
try {
 $bootstrap=$env:ISO_SCA_BOOTSTRAP;$root=$env:ISO_SCA_ROOT
 if((Get-FileHash -LiteralPath $bootstrap -Algorithm SHA256).Hash -ne $env:ISO_SCA_HASH){throw 'Bootstrap changed after pre-scan integrity check.'}
 if($env:ISO_SCA_QUICK -ne '1'){
  if([string]::IsNullOrWhiteSpace($env:ISO_SCA_FULL_AUTH_TIME)){throw 'Full SCA authorization missing.'}
  SafeLine "Full SCA user authorization: Yes; timestamp: $env:ISO_SCA_FULL_AUTH_TIME"
 }
 SafeLine "Bootstrap integrity: $env:ISO_SCA_INTEGRITY"
 SafeLine "Bootstrap SHA-256: $env:ISO_SCA_HASH"
  . $bootstrap *>&1 | ForEach-Object {SafeLine $_}
  if(!(Get-Command srcclr -ErrorAction SilentlyContinue)){throw 'Bootstrap did not initialize srcclr.'}
  if(Get-Variable SrcclrVersion -ErrorAction SilentlyContinue){SafeLine "Configured agent version: $SrcclrVersion"}
 # Probe the actual initialized agent, not the bootstrap variable or latest available version.
 # Use the same initialized child for the subsequent scan.
 $detected='';$versionExit=$null
 try{
  $global:LASTEXITCODE=$null
  $versionOutput=@(& srcclr --version *>&1 | ForEach-Object { [string]$_ })
  $versionExit=$LASTEXITCODE
  if($null -eq $versionExit -or $versionExit -eq 0){$detected=Get-AgentVersionFromOutput ($versionOutput -join "`n")}
 }catch{$detected=''}
 $gateFolder=$env:ISO_SCA_GATE_FOLDER
 if([string]::IsNullOrWhiteSpace($gateFolder) -or !(Test-Path -LiteralPath $gateFolder -PathType Container)){throw 'Agent version check: missing decision workspace.'}
 $requestId=[guid]::NewGuid().ToString('N')
 $requestFile=Join-Path $gateFolder 'agent-version-request.json';$decisionFile=Join-Path $gateFolder 'agent-version-decision.json'
 $requestData=[ordered]@{RequestId=$requestId;Detected=[string]$detected}
 [IO.File]::WriteAllText($requestFile+'.tmp',($requestData|ConvertTo-Json -Compress),[Text.UTF8Encoding]::new($false))
 [IO.File]::Move($requestFile+'.tmp',$requestFile)
 SafeLine ("Agent version preflight: "+$(if($detected){$detected}else{'Unavailable or ambiguous'}))
 if(!$detected){throw 'Agent version check blocked: version could not be established.'}
 if($detected -in @($env:ISO_SCA_BLOCKED_VERSIONS -split '[,;\s]+')){throw 'Agent version check blocked: administrator-prohibited version.'}
 $deadline=[DateTime]::UtcNow.AddMinutes(5)
 while(!(Test-Path -LiteralPath $decisionFile -PathType Leaf)){
  if([DateTime]::UtcNow -ge $deadline){throw 'Agent version check blocked: approval timed out.'}
  Start-Sleep -Milliseconds 200
 }
 if([DateTime]::UtcNow -ge $deadline){throw 'Agent version check blocked: approval timed out.'}
 $decision=Get-Content -LiteralPath $decisionFile -Raw -ErrorAction Stop|ConvertFrom-Json -ErrorAction Stop
 if($decision.RequestId -cne $requestId -or [string]$decision.Detected -cne $detected -or $decision.Allow -isnot [bool] -or !$decision.Allow){throw 'Agent version check blocked: not authorized.'}
 if([version]$detected -ne [version]$env:ISO_SCA_VERSION_REFERENCE -and ([string]$decision.AcknowledgedAt -eq '' -or $decision.Decision -ne 'Different version - operator acknowledged')){throw 'Agent version check blocked: acknowledgement missing.'}
 SafeLine ("Agent version authorization granted: "+$detected)
 Set-Location -LiteralPath $root
 if($env:ISO_SCA_SBOM -eq '1'){
  if($env:ISO_SCA_QUICK -ne '1'){throw 'SBOM agent scan requires Quick mode.'}
  $env:SRCCLR_NO_GIT='1';$env:SRCCLR_SBOM_SCAN='TRUE'
  foreach($n in @('SRCCLR_SCAN_COLLECTORS','SRCCLR_SKIP_COLLECTORS','SRCCLR_PIP_REQUIREMENTS_FILE','SRCCLR_NPM_SCOPE','SRCCLR_SCOPE','SRCCLR_SCM_URI','SRCCLR_SCM_REF','SRCCLR_SCM_REF_TYPE','SRCCLR_SCM_REV')){Remove-Item -LiteralPath ('Env:'+ $n) -ErrorAction SilentlyContinue}
  $sbomPath=$env:ISO_SCA_SBOM_FILE;$files=@(Get-ChildItem -LiteralPath $root -Force)
  if($files.Count -ne 1 -or $files[0].PSIsContainer -or ($files[0].Attributes -band [IO.FileAttributes]::ReparsePoint) -or $files[0].FullName -cne $sbomPath -or (Get-FileHash -LiteralPath $sbomPath -Algorithm SHA256).Hash -ne $env:ISO_SCA_SBOM_HASH){throw 'Working SBOM integrity/isolation check failed in child.'}
  SafeLine "Agent-based SBOM Quick Scan; original SHA-256: $env:ISO_SCA_SBOM_HASH"
 }
 $global:LASTEXITCODE=$null
  SafeLine "Requested npm/Yarn scope: $env:SRCCLR_NPM_SCOPE"
  SafeLine "Requested generic scope: $env:SRCCLR_SCOPE"
  $scanArgs=@('scan','.','--loud');if($env:ISO_SCA_QUICK -eq '1'){$scanArgs+='--quick'};if($env:ISO_SCA_DEBUG -eq '1'){$scanArgs+='--debug'}
 & srcclr @scanArgs *>&1 | ForEach-Object {SafeLine $_}
 $agentExit=$LASTEXITCODE
 if($null -eq $agentExit){throw 'Agent exit code unavailable; verify scan manually.'}
 if($env:ISO_SCA_SBOM -eq '1' -and (Get-FileHash -LiteralPath $env:ISO_SCA_SBOM_FILE -Algorithm SHA256).Hash -ne $env:ISO_SCA_SBOM_HASH){throw 'Working SBOM changed during scan.'}
 exit $agentExit
}catch{SafeLine $_.Exception.Message;exit 1}finally{Remove-Item Env:SRCCLR_API_TOKEN -ErrorAction SilentlyContinue}
'@
  $versionHelper='function Get-AgentVersionFromOutput {'+[Environment]::NewLine+${function:Get-AgentVersionFromOutput}.ToString()+[Environment]::NewLine+'}'+[Environment]::NewLine
  $child=$versionHelper+$child
  $encoded=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($child))
  $settings=@{SRCCLR_NPM_SCOPE=$script:activeNpmScope;SRCCLR_SCOPE=$script:activeGenericScope;PYTHONUTF8='1';SRCCLR_API_TOKEN=$token;ISO_SCA_BOOTSTRAP=$agent;ISO_SCA_DEBUG=$(if($agentSbom -or $debugBox.Checked){'1'}else{'0'});ISO_SCA_QUICK=$(if($scanChoice.SelectedIndex -ne 1){'1'}else{'0'});ISO_SCA_SBOM=$(if($agentSbom){'1'}else{'0'});ISO_SCA_ROOT=$script:scanRoot;SRCCLR_PIP_REQUIREMENTS_FILE=$(if($req){$req}else{$null});ISO_SCA_HASH=$script:approvedLauncherHash;ISO_SCA_INTEGRITY=$script:launcherIntegrityStatus;ISO_SCA_FULL_AUTH_TIME=$script:fullAuthorizationTime}
  $settings['VIRTUALENV_PYTHON']=$null;$settings['SRCCLR_SCAN_COLLECTORS']=$null
  $settings['ISO_SCA_GATE_FOLDER']=$script:logFolder
  $settings['ISO_SCA_VERSION_REFERENCE']=$script:activeVersionPolicy.Reference
  $settings['ISO_SCA_BLOCKED_VERSIONS']=($script:activeVersionPolicy.Blocked -join ',')
  $settings['ISO_SCA_SBOM_FILE']=if($agentSbom){$script:sbom.Copy}else{$null}
  $settings['ISO_SCA_SBOM_HASH']=if($agentSbom){$script:sbom.Hash}else{$null}
  if($agentSbom){$settings['SRCCLR_NO_GIT']='1';$settings['SRCCLR_SBOM_SCAN']='TRUE';$settings['SRCCLR_SKIP_COLLECTORS']=$null}
  $prior=@{};try{foreach($k in $settings.Keys){$prior[$k]=[Environment]::GetEnvironmentVariable($k,'Process');[Environment]::SetEnvironmentVariable($k,$settings[$k],'Process')};$script:scanProcess=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList @('-NoProfile','-NonInteractive','-EncodedCommand',$encoded) -WorkingDirectory $env:SystemRoot -RedirectStandardOutput $script:stdout -RedirectStandardError $script:stderr -NoNewWindow -PassThru;$null=$script:scanProcess.Handle}finally{foreach($k in $prior.Keys){[Environment]::SetEnvironmentVariable($k,$prior[$k],'Process')};$token=$null;$settings.Clear()}
  if($agentSbom){$script:scanRecords=@();foreach($key in @('SBOM Components','SBOM evidence')){[void]$script:sections.Remove($key);if($grids.ContainsKey($key)){Set-Grid $key @()}}}
  $script:exported=$false;$script:started=Get-Date;$script:lastActivity=$script:started;$scanOutput.Clear();$script:spinnerAngle=0;$spinner.Visible=$true;$spinnerTimer.Start();$spinLabel.Text="$script:activeMethod in progress...";$logButton.Enabled=$true;$source.ReadOnly=$true;$ref.ReadOnly=$true;$readyButton.Enabled=$false;$script:reportUrl='';$openReport.Enabled=$false;$resultStatus.Text='Scan running';$resultBrief.Clear();[void]$sections.Remove('Post-scan guidance');foreach($key in @('SCA summary','SCA vulnerabilities','SCA outdated libraries','SCA collectors','SCA warnings')){[void]$sections.Remove($key);Set-Grid $key @()};$sections['Assessment plan']=@(Get-Plan $script:result);Set-Grid 'Assessment plan' $sections['Assessment plan'];$script:barPhase=25;$activity.Visible=$true;$activity.Invalidate();$scopeBox.Enabled=$false;$debugBox.Enabled=$false;$script:cancelled=$false;$startScan.Enabled=$false;$scanChoice.Enabled=$false;$configPage.Enabled=$false;$cancelScan.Enabled=$true;$run.Enabled=$false;$save.Enabled=$false;$scanStatus.Text="Running $script:activeMethod; $script:launcherIntegrityStatus";$status.Text=$scanStatus.Text;$timer.Start()
 }catch{[void][Windows.Forms.MessageBox]::Show($_.Exception.Message)}
})
$cancelScan.Add_Click({
 if(!$script:scanProcess -or $script:scanProcess.HasExited){return}
 if([Windows.Forms.MessageBox]::Show('Cancel this scan? Partial results may be incomplete.','Confirm cancellation','YesNo','Warning') -ne 'Yes'){return}
 if($script:scanProcess.HasExited){return}
 $cancelScan.Enabled=$false;$script:cancelled=$true;$spinLabel.Text='Cancelling...';$scanStatus.Text='Cancelling scan...';$status.Text=$scanStatus.Text
 try{
  $killInfo=New-Object Diagnostics.ProcessStartInfo
  $killInfo.FileName=Join-Path $env:SystemRoot 'System32\taskkill.exe';$killInfo.Arguments="/PID $($script:scanProcess.Id) /T /F";$killInfo.UseShellExecute=$false;$killInfo.CreateNoWindow=$true
  $script:cancelProcess=[Diagnostics.Process]::Start($killInfo)
 }catch{$script:cancelled=$false;$cancelScan.Enabled=$true;$scanStatus.Text='Cancellation failed; retry or check VM processes.';$status.Text=$scanStatus.Text}
})
$form.Add_FormClosing({param($sender,$e) if($script:busyOperation){$e.Cancel=$true;return};if($script:scanProcess){$e.Cancel=$true;[void][Windows.Forms.MessageBox]::Show('Cancel the scan or wait for completion before closing.')}})
# Cleanup is deliberately limited to session-owned clone directories; logs remain evidence.
function Remove-OwnedTree([string]$path){
 $item=Get-Item -LiteralPath $path -Force -ErrorAction Stop
 if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){throw "Reparse point encountered; manual SecOps review required: $path"}
 if($item.PSIsContainer){
  foreach($child in @(Get-ChildItem -LiteralPath $path -Force -ErrorAction Stop)){Remove-OwnedTree $child.FullName}
 }
 Remove-Item -LiteralPath $path -Force -ErrorAction Stop
}
function Invoke-AssessmentCleanup([switch]$AutomaticSbom,[switch]$ManualSbomReset,[switch]$SilentSbomClose) {
 Write-AppDiagnostic 'UI' 'Cleanup requested'
 if($script:busyOperation -or $script:scanProcess -or $script:readinessRunning){return $false}
 if(!$script:ownedRoots.Count -and !$script:result){Reset-AssessmentSession;return $true}
 $message='Remove session-owned cloned repositories, SBOM working copies and files within those workspaces? REST API evidence folders are retained. Original SBOM files are retained. Diagnostic logs and exported reports are retained. If malware was detected, consult SecOps before deleting evidence.'
 if(!$script:exported -and $script:result){$message+="`r`nWARNING: HTML evidence has not been exported. Export first if needed."}
 if(!$SilentSbomClose -and !$ManualSbomReset -and (!$AutomaticSbom -or (!$script:exported -and $script:scanRecords.Count))){if([Windows.Forms.MessageBox]::Show($message,'Confirm cleanup','YesNo','Warning') -ne 'Yes'){return $false}}
 $fail=@();$removed=0
 foreach($path in @($script:ownedRoots.ToArray())){
  try{
   $full=[IO.Path]::GetFullPath($path);$temp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
   if([IO.Path]::GetDirectoryName($full) -ne $temp -or [IO.Path]::GetFileName($full) -notmatch '^isa-[a-f0-9]{16}$'){throw 'Unexpected workspace path.'}
   $parent=Get-Item -LiteralPath $temp -Force -ErrorAction Stop
   while($parent){if($parent.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Temporary directory ancestry contains a reparse point.'};$parent=$parent.Parent}
   if(Test-Path -LiteralPath $full){Remove-OwnedTree $full}
   if(Test-Path -LiteralPath $full){throw 'Workspace remains.'}
   [void]$script:ownedRoots.Remove($path);$removed++
  }catch{$fail+= "$path : $($_.Exception.Message)"}
 }
 $script:scanRoot=$null;$startScan.Enabled=$false;$readyButton.Enabled=$false;$scopeBox.Enabled=$false
 $msg="Cleanup $(if($fail.Count){'incomplete'}else{'completed'}): $removed workspace(s) removed or already absent. Diagnostic logs retained."
 if($fail.Count){$msg+="`r`n"+($fail -join "`r`n")}
 Write-AppDiagnostic 'CLEANUP' ('removed='+$removed+' | failures='+$fail.Count+' | silentClose='+[bool]$SilentSbomClose);$status.Text=$msg;$script:warningText+="`r`n$(Get-Date -Format o) $msg";$views['Warnings'].Text=$script:warningText
 if(($SilentSbomClose -and $fail.Count) -or (!$SilentSbomClose -and !$ManualSbomReset -and (!$AutomaticSbom -or $fail.Count))){[void][Windows.Forms.MessageBox]::Show($msg,'Assessment cleanup')}
 if(!$fail.Count -and !$SilentSbomClose){Reset-AssessmentSession;$status.Text=$msg+' Ready for new assessment.'}
 if($ManualSbomReset){
  if($fail.Count){[void][Windows.Forms.MessageBox]::Show('Assessment reset incomplete. Temporary workspace could not be removed. Review warnings and retry.','Assessment Reset Incomplete')}
  else{$status.Text='SBOM assessment reset. Select another SBOM file.';[void][Windows.Forms.MessageBox]::Show("The current SBOM assessment has been successfully reset.`r`n`r`nYour original SBOM file and previously exported assessment reports have been preserved.`r`n`r`nYou may now import another SBOM to begin a new assessment.",'Assessment Reset Completed')}
 }
 return ($fail.Count -eq 0)
}
$cleanup.Add_Click({
 # Only bypass confirmation for a known SBOM-only workspace; retain repository safeguards.
 $sbomOnly=($scanChoice.SelectedIndex -in @(2,3) -and $script:sbom -and $script:ownedRoots.Count -eq 1 -and $script:ownedRoots[0] -eq (Split-Path -Parent $script:sbom.Copy))
 [void](Invoke-AssessmentCleanup -ManualSbomReset:$sbomOnly)
})
$form.Add_FormClosing({param($sender,$e) if(!$e.Cancel -and $script:ownedRoots.Count){ $onlySbom=($script:sbom -and $script:ownedRoots.Count -eq 1 -and $script:ownedRoots[0] -eq (Split-Path -Parent $script:sbom.Copy));if(!(Invoke-AssessmentCleanup -SilentSbomClose:$onlySbom)){$e.Cancel=$true}}})

# Recommend a matching Python major/minor from the launcher inventory; analyst reviews path.
# Explicit save always includes the selected token; no optional persistence checkbox.
$configButtons=New-Object Windows.Forms.FlowLayoutPanel;$configButtons.FlowDirection='LeftToRight';$configButtons.WrapContents=$false;$configButtons.AutoSize=$true;$configButtons.AutoSizeMode='GrowAndShrink';$configButtons.Margin=New-Object Windows.Forms.Padding(0);$cfg.Controls.Add($configButtons)
$saveCfg=New-Object Windows.Forms.Button;$saveCfg.Text='Save Veracode Configuration';$saveCfg.Size=New-Object Drawing.Size(280,36);$configButtons.Controls.Add($saveCfg)
$loadCfg=New-Object Windows.Forms.Button;$loadCfg.Text='Load Veracode Configuration';$loadCfg.Size=New-Object Drawing.Size(280,36);$configButtons.Controls.Add($loadCfg)
$saveCfg.Add_Click({
 $d=$null;$secret=$null;$settings=$null;$check=$null
 try{
  $secret=Get-ScanToken
  if(($hmacId.Text -or $hmacSecret.Text) -and ($hmacId.Text.Trim() -notmatch '^[0-9a-fA-F]{32}$' -or $hmacSecret.Text.Trim() -notmatch '^[0-9a-fA-F]{128}$')){throw 'Invalid HMAC credential format.'}
  if([Windows.Forms.MessageBox]::Show('Save Veracode credentials in plaintext? Anyone with access to the JSON file can read it. Store it securely and do not share it.','Confirm credential storage','YesNo') -ne 'Yes'){return}
  $settings=@{SchemaVersion=8;Path=$bootBox.Text;ScopePolicy=$policyBox.SelectedIndex;ApiToken=$secret;HmacApiId=$hmacId.Text.Trim();HmacApiSecret=$hmacSecret.Text.Trim()}
  $d=New-Object Windows.Forms.SaveFileDialog;$d.Filter='JSON (*.json)|*.json';$d.FileName='ISO-bootstrap.json';$d.InitialDirectory=[Environment]::GetFolderPath('LocalApplicationData');$d.OverwritePrompt=$true
  if($d.ShowDialog() -eq 'OK'){
   if($script:scanRoot -and [IO.Path]::GetFullPath($d.FileName).StartsWith($script:scanRoot+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Do not save credentials inside the scanned repository.'}
   foreach($owned in $script:ownedRoots){if([IO.Path]::GetFullPath($d.FileName).StartsWith($owned+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Do not save credentials in temporary workspaces.'}}
   $settings|ConvertTo-Json|Set-Content -LiteralPath $d.FileName -Encoding UTF8 -ErrorAction Stop
   $check=Get-Content -LiteralPath $d.FileName -Raw -ErrorAction Stop|ConvertFrom-Json -ErrorAction Stop
   if($check.SchemaVersion -ne 8 -or $check.HmacApiId -cne $settings.HmacApiId -or $check.HmacApiSecret -cne $settings.HmacApiSecret -or $check.ApiToken -cne $secret -or $check.Path -cne $settings.Path -or $check.ScopePolicy -ne $settings.ScopePolicy){throw 'Saved configuration verification failed.'}
   $configStatus.Text='Configuration saved and verified. Credentials stored in plaintext.'
  }
 }catch{$configStatus.Text='Configuration not verified as saved. Check required fields and file permissions.';[void][Windows.Forms.MessageBox]::Show('Save failed or was not verified. Check HMAC credential format and destination permissions.','Configuration')}
 finally{$secret=$null;$check=$null;if($settings){$settings.Clear()};if($d){$d.Dispose()}}
})
$loadCfg.Add_Click({
 $d=$null;$secure=$null;$ptr=[IntPtr]::Zero;$restored=$null;$j=$null
 try{
  $d=New-Object Windows.Forms.OpenFileDialog;$d.Filter='JSON (*.json)|*.json'
  if($d.ShowDialog() -ne 'OK'){return}
  $j=Get-Content -LiteralPath $d.FileName -Raw -ErrorAction Stop|ConvertFrom-Json -ErrorAction Stop
  if(!$j.PSObject.Properties['Path']){throw 'Invalid settings file.'}
  $bootBox.Text=[string]$j.Path;$policyBox.SelectedIndex=0
  $migration=@();if($j.PSObject.Properties['AgentMode'] -and $j.AgentMode -eq 1){$bootBox.Clear();$migration+='Native executable mode retired; select an approved bootstrap.'}
  if($j.PSObject.Properties['NpmScope'] -and [string]$j.NpmScope -in @('production','development')){$migration+='Legacy npm/Yarn scope superseded; Automatic now requests all.'}
  if($j.PSObject.Properties['ScopePolicy'] -and $j.ScopePolicy -in @(0,1)){$policyBox.SelectedIndex=[int]$j.ScopePolicy}
  $hmacId.Text=[string]$j.HmacApiId;$hmacSecret.Text=[string]$j.HmacApiSecret;$showHmac.Checked=$false
  $tokenBox.Clear();$showToken.Checked=$false
  if($j.PSObject.Properties['ApiToken'] -and $j.ApiToken){
   $tokenBox.Text=[string]$j.ApiToken
   $configStatus.Text='Veracode configuration restored successfully.'
  }elseif($j.PSObject.Properties['TokenDPAPI'] -and $j.TokenDPAPI){
   try{
    $secure=ConvertTo-SecureString -String ([string]$j.TokenDPAPI) -ErrorAction Stop
    $ptr=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    $restored=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
    $tokenBox.Text=$restored
    $configStatus.Text='Veracode configuration restored successfully.'
   }catch{$tokenBox.Clear();$configStatus.Text='Bootstrap settings loaded, but token could not be decrypted. Enter token manually; use the original Windows account and computer.'}
  }else{$configStatus.Text='Settings loaded without token. Enter token ; bootstrap integrity will be validated before scanning.'}
  if($migration.Count){$configStatus.Text+=' '+($migration -join ' ')}
 }catch{$configStatus.Text='Unable to load settings. Check file format and permissions.'}
 finally{if($ptr -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)};if($secure){$secure.Dispose()};$restored=$null;$j=$null;if($d){$d.Dispose()}}
})
# v2.33.13: advisory readiness checks; never execute repository wrappers or build scripts.
# Session-only approval of exact executable content. No approval is inferred from PATH or signature.
$script:versionApprovals=@{}
function Invoke-ReadinessVersion($path,$arguments){
 $full=[IO.Path]::GetFullPath($path)
 if($full.StartsWith('\\') -or ($script:scanRoot -and $full.StartsWith($script:scanRoot.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase))){return [pscustomobject]@{Skipped=$true;ExitCode=-1;Output='Version unverified: unsafe path'}}
 # Reject reparse points in the executable or its ancestors (including junctions).
 $item=Get-Item -LiteralPath $full -Force -ErrorAction Stop
 while($item){if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){return [pscustomobject]@{Skipped=$true;ExitCode=-1;Output='Version unverified: reparse point'}};if($item -is [IO.FileInfo]){$item=$item.Directory}else{$item=$item.Parent}}
 $hash=(Get-FileHash -LiteralPath $full -Algorithm SHA256 -ErrorAction Stop).Hash
 $key=$full+'|'+$hash
 if(!$script:versionApprovals.ContainsKey($key)){
  $choice=[Windows.Forms.MessageBox]::Show("Allow the utility to verify the version of the following installed software during this session?`r`n`r`n$full`r`n`r`nThis check is intended only to verify the installed software version. It does not request additional package downloads, software installation or upgrades.`r`n`r`nOnly approve department-authorized software.",'Verify Installed Software Version','YesNo')
  $script:versionApprovals[$key]=($choice -eq 'Yes')
 }
 if(!$script:versionApprovals[$key]){return [pscustomobject]@{Skipped=$true;ExitCode=-1;Output='Detected; version not approved'}}
 $psi=New-Object Diagnostics.ProcessStartInfo
 $psi.UseShellExecute=$false;$psi.CreateNoWindow=$true;$psi.RedirectStandardOutput=$true;$psi.RedirectStandardError=$true;$psi.WorkingDirectory=$env:SystemRoot
 $psi.FileName=$full;$psi.Arguments=$arguments
 if([IO.Path]::GetExtension($full) -in @('.cmd','.bat')){
  if($full -match '[%&|<>^!"\r\n]'){return [pscustomobject]@{Skipped=$true;ExitCode=-1;Output='Version unverified: unsafe wrapper path'}}
  $psi.FileName=Join-Path $env:SystemRoot 'System32\cmd.exe';$psi.Arguments='/d /s /c ""'+$full+'" '+$arguments+'"'
 }
 # Do not inherit repository-local or relative PATH entries, or Python import overrides.
 $safePath=@(foreach($d in ($env:Path -split ';')){if($d -and [IO.Path]::IsPathRooted($d) -and !$d.StartsWith('\\')){try{$f=[IO.Path]::GetFullPath($d);if(!$script:scanRoot -or ($f -ne $script:scanRoot -and !$f.StartsWith($script:scanRoot.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase))){$f}}catch{}}})
 $psi.EnvironmentVariables['PATH']=$safePath -join ';';$psi.EnvironmentVariables.Remove('PYTHONPATH');$psi.EnvironmentVariables.Remove('PYTHONHOME');$psi.EnvironmentVariables.Remove('SRCCLR_API_TOKEN')
 if([IO.Path]::GetFileName($full) -ieq 'python.exe'){$psi.Arguments='-I '+$arguments}
 $proc=New-Object Diagnostics.Process;$proc.StartInfo=$psi
 try{
  [void]$proc.Start();$stdout=$proc.StandardOutput.ReadToEndAsync();$stderr=$proc.StandardError.ReadToEndAsync()
   $deadline=[DateTime]::UtcNow.AddSeconds(10);while(!$proc.HasExited -and [DateTime]::UtcNow -lt $deadline){[Windows.Forms.Application]::DoEvents();[Threading.Thread]::Sleep(30)}
  if(!$proc.HasExited){try{$proc.Kill()}catch{};return [pscustomobject]@{Skipped=$false;ExitCode=-1;Output='Version check timed out (10 seconds)'}}
  if(!$stdout.Wait(1000) -or !$stderr.Wait(1000)){return [pscustomobject]@{Skipped=$false;ExitCode=-1;Output='Version output incomplete'}}
  $output=(($stdout.Result+"`n"+$stderr.Result) -split '\r?\n' | Where-Object {$_} | Select-Object -First 4) -join ' | '
  return [pscustomobject]@{Skipped=$false;ExitCode=$proc.ExitCode;Output=$output}
 }finally{$proc.Dispose()}
}
# Read Composer manifests as data only; never invoke repository scripts here.
function Get-ComposerReadinessEvidence($r){
 $hits=@($r.Rows|Where-Object Category -eq 'Composer')
 foreach($e in $hits){
  $reason='Manifest contents unverified; review before installing.';$kind='Unverified'
  try{
   $p=Join-Path $script:scanRoot $e.Path
   $f=Get-Item -LiteralPath $p -ErrorAction Stop
   if($f.Length -gt 1048576 -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Manifest not eligible for content inspection'}
   $j=Get-Content -LiteralPath $p -Raw -ErrorAction Stop|ConvertFrom-Json -ErrorAction Stop
   if($null -eq $j -or $j -isnot [pscustomobject]){throw 'Unexpected manifest structure'}
   if($f.Name -eq 'composer.lock'){$kind='Dependency evidence';$reason='Composer lock file present; review locked packages and collector coverage.'}
   else{
    $names=@(foreach($key in @('require','require-dev')){if($j.PSObject.Properties[$key]){$obj=$j.$key;if($null -ne $obj -and $obj -isnot [pscustomobject]){throw 'Unexpected dependency structure'};if($obj){$obj.PSObject.Properties.Name}}})
    if($names.Count){$kind='Dependency evidence';$reason='Declared Composer requirements: '+($names -join ', ')}
    elseif($j.PSObject.Properties['scripts'] -or $j.PSObject.Properties['autoload'] -or $j.PSObject.Properties['autoload-dev']){$kind='Unverified';$reason='No declared dependencies; scripts or autoload metadata present. Review scope.'}
    else{$kind='Metadata only';$reason='No require or require-dev entries detected; may be distribution metadata. No native installation requirement established.'}
   }
  }catch{}
  [pscustomobject]@{Path=$e.Path;Kind=$kind;Reason=$reason}
 }
}
function Get-Readiness($r){
 $specs=@(
 @('Python','Python / pip|Python project|Python lock file|Pipenv','python.exe','--version','https://www.python.org/downloads/windows/'),
 @('pip','Python / pip','python.exe','-m pip --version','https://pip.pypa.io/en/stable/installation/'),
 @('Node.js','JavaScript','node.exe','--version','https://nodejs.org/en/download'),
 @('npm','JavaScript / npm ecosystem','npm.cmd','--version','https://nodejs.org/en/download'),
 @('Yarn','JavaScript lock file','yarn.cmd','--version','https://yarnpkg.com/getting-started/install'),
 @('pnpm','JavaScript lock file','pnpm.cmd','--version','https://pnpm.io/installation'),
 @('Java JDK','Maven|Gradle','javac.exe','-version','https://adoptium.net/'),
 @('Maven','Maven','mvn.cmd','--version','https://maven.apache.org/download.cgi'),
 @('Gradle','Gradle','gradle.bat','--version','https://gradle.org/releases/'),
 @('.NET SDK','NuGet','dotnet.exe','--list-sdks','https://dotnet.microsoft.com/download'),
 @('Go','Go modules','go.exe','version','https://go.dev/dl/'),
 @('Cargo','Cargo','cargo.exe','--version','https://rustup.rs/'),
 @('PHP','Composer','php.exe','--version','https://windows.php.net/download/'),
 @('Composer','Composer','composer.bat','--version','https://getcomposer.org/download/'),
 @('Ruby','Bundler','ruby.exe','--version','https://rubyinstaller.org/'),
 @('Bundler','Bundler','bundle.bat','--version','https://bundler.io/'),
 @('Poetry','Python lock file','poetry.exe','--version','https://python-poetry.org/docs/'),
 @('Pipenv','Pipenv|Python lock file','pipenv.exe','--version','https://pipenv.pypa.io/'))
 $composerEvidence=@(Get-ComposerReadinessEvidence $r)
 $ind=@($r.Runtimes.ToArray())
 foreach($e in @($r.Rows | Where-Object {$_.Category -ne 'Potential bundled dependency'} | Sort-Object Path -Unique)){
  $leaf=[IO.Path]::GetFileName($e.Path);$p=Join-Path $script:scanRoot $e.Path
  if($leaf -notin @('package.json','global.json','go.mod','pom.xml','build.gradle','build.gradle.kts','.python-version','.nvmrc','.node-version','pyproject.toml','Gemfile','Gemfile.lock','.ruby-version')){continue}
  try{if((Get-Item -LiteralPath $p).Length -gt 1048576){continue};$c=Get-Content -LiteralPath $p -Raw
   $extra=@()
   if($leaf -eq '.ruby-version' -and $c.Trim()){$extra+=,@('Ruby',$c.Trim())}
   if($leaf -eq 'Gemfile' -and $c -match '(?m)^\s*ruby\s+["'']([^"'']+)["'']'){$extra+=,@('Ruby',$Matches[1])}
   if($leaf -eq 'Gemfile.lock'){
    if($c -match '(?m)^RUBY VERSION\s*\r?\n\s*ruby\s+([^\r\n]+)'){$extra+=,@('Ruby',$Matches[1].Trim())}
    if($c -match '(?m)^BUNDLED WITH\s*\r?\n\s*([^\r\n]+)'){$extra+=,@('Bundler',$Matches[1].Trim())}
    foreach($m in [regex]::Matches($c,'(?m)^\s{4,}bundler\s+\(([^)]+)\)')){$extra+=,@('Bundler',$m.Groups[1].Value)}
   }
   if($leaf -eq 'global.json'){$j=$c|ConvertFrom-Json;if($j.sdk.version){$extra+=,@('.NET SDK',[string]$j.sdk.version)}}
   if($leaf -eq 'package.json'){$j=$c|ConvertFrom-Json;if($j.packageManager -match '^(npm|yarn|pnpm)@(.+)$'){$extra+=,@($Matches[1],$Matches[2])}}
   if($leaf -eq 'go.mod' -and $c -match '(?m)^go\s+([\d.]+)'){$extra+=,@('Go',$Matches[1])}
   if($leaf -eq 'pom.xml' -and $c -match '<(?:maven.compiler.release|maven.compiler.target|java.version)>([^<]+)'){$extra+=,@('Java JDK',$Matches[1])}
   if($leaf -match '^build\.gradle' -and $c -match 'JavaLanguageVersion\.of\(\s*(\d+)\s*\)'){$extra+=,@('Java JDK',$Matches[1])}
   foreach($x in $extra){if($x.Count -eq 2){$ind+= [pscustomobject]@{Runtime=$x[0];Version=$x[1];Basis='Version identified in repository files; confirm suitability';Path=$e.Path}}}
  }catch{}
 }
 foreach($s in $specs){
  $name=$s[0];$hits=@($r.Rows|Where-Object {$_.Category -match $s[1]})
  if($name -eq 'Yarn'){$hits=@($hits|Where-Object Path -match '(^|[\\/])yarn\.lock$')}
  if($name -eq 'pnpm'){$hits=@($hits|Where-Object Path -match 'pnpm-lock\.yaml$')}
  if($name -eq 'Poetry'){$hits=@($hits|Where-Object Path -match 'poetry\.lock$')}
  if($name -eq 'Pipenv'){$hits=@($hits|Where-Object Path -match 'Pipfile(\.lock)?$')}
  $aliases=switch($name){'Python'{@('python','.python-version','runtime.txt')};'Node.js'{@('node','.nvmrc','.node-version')};'Java JDK'{@('Java JDK','openjdk','eclipse-temurin')};default{@($name)}}
  $req=@($ind|Where-Object {$_.Runtime -in $aliases});
  # Exclude executable paths and shell expressions from version comparison; raw discovery remains exported.
  if($name -in @('Python','Node.js')){$req=@($req|Where-Object {$_.Version.Trim() -match '^(?:[<>=~!^]+\s*)?v?\d+(?:\.\d+)*(?:\.x)?(?:-[a-zA-Z0-9][\w.-]*)?(?:\s*,\s*[<>=~!^]+\s*\d+(?:\.\d+)*)*$'})};if(!$hits.Count -and !$req.Count){continue}
  $metadataOnly=($name -in @('PHP','Composer') -and $composerEvidence.Count -gt 0 -and !@($composerEvidence|Where-Object Kind -ne 'Metadata only').Count)
  $path=Find-Installed $s[2]
  $installed='Not found';$state='Missing / review';$action='Obtain approved compatible software if needed for the scan.'
  if($path -and $metadataOnly){$installed='Detected; version check not needed for metadata-only evidence';$state='Review required'}
  elseif($path){$installed='Detected; version not checked';$state='Review required';$action='Check whether the installed version meets the repository requirements.'
   if($true){try{
    $probe=Invoke-ReadinessVersion $path $s[3]
    $installed=$probe.Output;$exit=$probe.ExitCode
    if($probe.Skipped){$state='Review required'}elseif($exit -ne 0){$state='Probe failed'}else{$state='Detected / review'}
    if($exit -eq 0 -and !$probe.Skipped -and $name -eq 'Java JDK'){
     $actualJava=Get-JavaMajor $installed
     $expectedJava=@($req|ForEach-Object {Get-JavaMajor $_.Version}|Select-Object -Unique)
     if($actualJava -and $expectedJava.Count -eq 1){if($actualJava -ne $expectedJava[0]){$state='Version mismatch / review'}else{$state='Version indicators match'}}
    }
    if($exit -eq 0 -and $name -in @('Python','Node.js','npm','pip','Ruby','Bundler') -and $installed -match '(?<!\d)(\d+\.\d+\.\d+)'){
     $actual=[version]$Matches[1];$known=0;$bad=0;$unknown=0
     foreach($q in $req){$v=$q.Version.Trim();if($v -match '^(\d+)\.(\d+)(?:-[\w.-]+)?$'){$known++;if($actual.Major -ne [int]$Matches[1] -or $actual.Minor -ne [int]$Matches[2]){$bad++}}
      elseif($v -match '^(\d+)(?:-[\w.-]+)?$'){$known++;if($actual.Major -ne [int]$Matches[1]){$bad++}}
      elseif($v -match '^>=\s*(\d+\.\d+(?:\.\d+)?)$'){$known++;$min=$Matches[1];if(($min -split '\.').Count -eq 2){$min+='.0'};if($actual -lt [version]$min){$bad++}}
      elseif($v -match '^(\d+\.\d+\.\d+)$'){$known++;if($actual -ne [version]$Matches[1]){$bad++}}else{$unknown++}}
     if($bad){$state='Version mismatch / review'}elseif($known -and !$unknown){$state='Version indicators match';$action='Verify collector and project build compatibility before scanning.'}
    }
   }catch{$state='Probe failed';$installed=$_.Exception.Message}}
  }
  $required=($req|ForEach-Object {$_.Version}|Select-Object -Unique) -join '; ';if(!$required){$required='Not specified / review project documentation'}
  $manifestEvidence=if($name -in @('PHP','Composer')){($composerEvidence|ForEach-Object {"$($_.Path): $($_.Reason)"}) -join '; '}else{''}
  [pscustomobject]@{ManifestContentEvidence=$manifestEvidence;MetadataOnly=$metadataOnly;Tool=$name;Status=$state;ProjectVersion=$required;Installed=$installed;Executable=$path;Evidence=(($req|ForEach-Object {"$($_.Path): $($_.Version) [$($_.Basis)]"}) -join '; ');Manifest=(($hits|Select-Object -ExpandProperty Path -Unique|Select-Object -First 8) -join '; ');Action=$action;OfficialDownload=$s[4]}
 }
}
$readyPage=New-Object Windows.Forms.TabPage;$readyPage.Text='Scan readiness';$tabs.TabPages.Add($readyPage)
# Explicit layout rows avoid overlapping docked controls and hidden column headers.
$readyLayout=New-Object Windows.Forms.TableLayoutPanel;$readyLayout.Dock='Fill';$readyLayout.ColumnCount=1;$readyLayout.AutoSize=$false;[void]$readyLayout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Percent,100)));$readyLayout.RowCount=6;$readyLayout.Padding=New-Object Windows.Forms.Padding(8)
foreach($h in @(76,42,38,42)){[void]$readyLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::Absolute,$h)))}
[void]$readyLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::Percent,35)))
[void]$readyLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::Percent,65)))
$readyPage.Controls.Add($readyLayout)
$readyHeader=New-Object Windows.Forms.Label;$readyHeader.Dock='Fill';$readyHeader.Text="SCAN READINESS | Software needed for Full SCA`r`nReview recommended actions. Install approved tools only when needed. Installed version checks run automatically for session-approved tools.";$readyLayout.Controls.Add($readyHeader,0,0)
$readyBar=New-Object Windows.Forms.FlowLayoutPanel;$readyBar.Dock='Fill';$readyBar.WrapContents=$true;$readyLayout.Controls.Add($readyBar,0,1)
$readyButton=New-Object Windows.Forms.Button;$readyButton.Text='Refresh Software Readiness';$readyButton.AutoSize=$true;$readyBar.Controls.Add($readyButton)
$readyNote=New-Object Windows.Forms.Label;$readyNote.Dock='Fill';$readyNote.Text='Not assessed. Discover a repository to assess automatically.';$readyLayout.Controls.Add($readyNote,0,2)
$scopeBar=New-Object Windows.Forms.FlowLayoutPanel;$scopeBar.Dock='Fill';$scopeBar.WrapContents=$true;$readyLayout.Controls.Add($scopeBar,0,3)
$scopeLabel=New-Object Windows.Forms.Label;$scopeLabel.Text='Installation recommendation mode:';$scopeLabel.AutoSize=$true;$scopeBar.Controls.Add($scopeLabel)
$readyScope=New-Object Windows.Forms.ComboBox;$readyScope.DropDownStyle='DropDownList';$readyScope.Width=350;[void]$readyScope.Items.Add('Evaluate installation necessity (all ecosystems)');[void]$readyScope.Items.Add('Python pip prerequisites only');[void]$readyScope.Items.Add('Native collection prerequisites (all ecosystems)');$readyScope.SelectedIndex=0;$scopeBar.Controls.Add($readyScope)
$readyGrid=New-Object Windows.Forms.DataGridView;$readyGrid.ShowCellToolTips=$false;$readyGrid.Dock='Fill';$readyGrid.AutoSize=$false;$readyGrid.MinimumSize=New-Object Drawing.Size(0,0);$readyGrid.ReadOnly=$true;$readyGrid.AllowUserToAddRows=$false;$readyGrid.AllowUserToDeleteRows=$false;$readyGrid.RowHeadersVisible=$false;$readyGrid.ColumnHeadersVisible=$true;$readyGrid.ColumnHeadersHeightSizeMode='AutoSize';$readyGrid.AutoGenerateColumns=$false;$readyGrid.AutoSizeColumnsMode='None';$readyGrid.ScrollBars='Both';$readyGrid.AllowUserToResizeColumns=$true;$readyGrid.DefaultCellStyle.WrapMode='True';$readyGrid.AutoSizeRowsMode='AllCells';$readyGrid.SelectionMode='FullRowSelect';$readyGrid.MultiSelect=$false;$readyGrid.BackgroundColor=[Drawing.Color]::White
foreach($def in @(@('Tool','Software',110),@('RecommendedVersion','Version guidance',120),@('VersionEvidence','Version evidence',320),@('DisplayInstalled','Installed',260),@('Necessity','Installation guidance',170))){$col=New-Object Windows.Forms.DataGridViewTextBoxColumn;$col.Name=$def[0];$col.DataPropertyName=$def[0];$col.HeaderText=$def[1];$col.MinimumWidth=65;$col.Width=$def[2];[void]$readyGrid.Columns.Add($col)}
$downloadCol=New-Object Windows.Forms.DataGridViewLinkColumn;$downloadCol.Name='OfficialDownload';$downloadCol.DataPropertyName='OfficialDownload';$downloadCol.HeaderText='Official download';$downloadCol.MinimumWidth=100;$downloadCol.Width=310;[void]$readyGrid.Columns.Add($downloadCol)
foreach($def in @(@('ScopeAction','Recommended action',420),@('CoverageImpact','Assessment impact',360))){$col=New-Object Windows.Forms.DataGridViewTextBoxColumn;$col.Name=$def[0];$col.DataPropertyName=$def[0];$col.HeaderText=$def[1];$col.MinimumWidth=140;$col.Width=$def[2];[void]$readyGrid.Columns.Add($col)}
$readyGrid.Columns['Tool'].Frozen=$true;$readyLayout.Controls.Add($readyGrid,0,4);$grids['Scan readiness']=$readyGrid
$readyDetails=New-Object Windows.Forms.TabControl;$readyDetails.Dock='Fill';$readyLayout.Controls.Add($readyDetails,0,5)
$actionPage=New-Object Windows.Forms.TabPage;$actionPage.Text='Recommended next steps';$readyDetails.TabPages.Add($actionPage)
$actionText=New-Object Windows.Forms.RichTextBox;$actionText.Dock='Fill';$actionText.ReadOnly=$true;$actionText.DetectUrls=$true;$actionText.BackColor=[Drawing.Color]::White;$actionPage.Controls.Add($actionText)
$detailPage=New-Object Windows.Forms.TabPage;$detailPage.Text='Selected software - evidence';$readyDetails.TabPages.Add($detailPage)
$detailText=New-Object Windows.Forms.RichTextBox;$detailText.Dock='Fill';$detailText.ReadOnly=$true;$detailText.DetectUrls=$true;$detailText.BackColor=[Drawing.Color]::White;$detailPage.Controls.Add($detailText)
# Normalize legacy Java notation without treating arbitrary constraints as exact versions.
function Get-JavaMajor($value){
 $v=([string]$value).Trim()
 if($v -match '^(?:javac\s+)?1\.(\d+)(?:\.\d+)*(?:_\d+)?(?:[-+][\w.-]+)?$'){return [int]$Matches[1]}
 if($v -match '^(?:javac\s+)?(\d+)(?:\.\d+)*(?:[-+][\w.-]+)?$'){return [int]$Matches[1]}
}
function Get-VersionDownload($tool,$version,$fallback){
 if($tool -eq 'Java JDK'){$java=Get-JavaMajor $version;if($java -gt 0){return "https://adoptium.net/temurin/releases/?version=$java"};return $fallback}
 if($version -notmatch '^v?(\d+)(?:\.(\d+))?(?:\.(\d+))?$'){return $fallback}
 $major=$Matches[1];$minor=$Matches[2];$patch=$Matches[3];$v=$version.TrimStart('v')
 switch($tool){
  'Node.js' {return "https://nodejs.org/dist/latest-v$major.x/"}
  'Python' {if($minor -and $patch){return ('https://www.python.org/downloads/release/python-'+($v -replace '\.','')+'/')}}
  '.NET SDK' {if($minor){return "https://dotnet.microsoft.com/en-us/download/dotnet/$major.$minor"}}
  'Maven' {if($minor -and $patch){return "https://archive.apache.org/dist/maven/maven-$major/$v/"}}
  'Gradle' {return "https://gradle.org/releases/#$v"}
 }
 return $fallback
}
function Open-ReadinessDownload($url){
 $allowed=@($script:sections['Scan readiness']|ForEach-Object {$_.OfficialDownload})
 if($url -in $allowed -and $url -match '^https://'){if([Windows.Forms.MessageBox]::Show("Open official download page?`r`n$url`r`nUse only department-approved software.",'Confirm','YesNo') -eq 'Yes'){Start-Process $url}}
}
function Add-ScopeGuidance($item,$mode,$r){
 $v=[string]$item.ProjectVersion;$name=$item.Tool;$missing=$item.Status -eq 'Missing / review'
 $pipScope=$name -in @('Python','pip');$outside=$mode -eq 1 -and !$pipScope
 $version=$v
 if($name -in @('Python','Node.js')){$version=(($v -split ';\s*'|ForEach-Object {if($_ -match '^(\d+(?:\.\d+)?)-[\w.-]+$'){"$($Matches[1]).x (image series)"}else{$_}}|Select-Object -Unique) -join '; ')}
 if($v -match '^(\d+(?:\.\d+)?)-[\w.-]+$'){$version="$($Matches[1]).x (inferred)"}
 if($name -eq 'Node.js' -and $v -match '^22-bookworm-slim;\s*>=22\.12\.0$'){$version='22.x (>=22.12.0; inferred series)'}
 if($v -like 'Not specified*'){$version='Required version unknown'}
 $display=$item.Installed
 if($missing){$display='Not detected on this computer'}
 if($display -match '^(?:Python |pip |v)?(\d+\.\d+\.\d+|\d+\.\d+)(?:\s|$)'){$display=$Matches[1]}
 $necessity='Review required';$reason='Check whether the software is needed for the assessment before installing it.'
 $impact='This check does not confirm which software packages will be assessed.'
 $hint='Review the repository instructions. Do not install software just because it is missing.'
 $lock=@($r.Rows|Where-Object {$_.Path -match '(^|[\\/])package-lock\.json$'}).Count -gt 0
 if($outside){$necessity='Outside selected scope';$reason='Not needed for the intended Python pip collection.';$impact='Other ecosystems may still be attempted by the root Full SCA scan; verify their coverage separately.';$hint='No installation recommended for this scope.'}
 elseif($pipScope -and ($mode -eq 1 -or @($r.Rows|Where-Object Category -eq 'Python / pip').Count -gt 0)){
  $reason='Native pip dependency resolution needs a compatible Python interpreter and its pip module.';$impact='Without working Python and pip, native pip collection may fail.'
  if($missing){$necessity='Needed for Python package checks';$hint='Provision an approved compatible Python distribution with pip; verify pip using that interpreter.'}
  elseif($item.Status -eq 'Version indicators match'){$necessity='Version matches - verify scan results';$hint='No additional installation indicated by version evidence.'}
  else{$necessity='Installed - review compatibility';$hint='Verify the selected interpreter and pip version/functionality; do not reinstall solely on this result.'}
 }elseif($name -in @('Node.js','npm')){
  $reason='Node.js and npm support native JavaScript dependency collection.'
  if($lock){$reason+=' A package-lock.json is present; lock-file collection may be an alternative if supported.'}
  $impact='Without native tools, collection may fall back or fail; confirm actual JavaScript inventory in Veracode.'
  if($missing){$necessity='May need to install';if($mode -eq 2){$necessity='Needed for JavaScript package checks'};$hint='First verify whether native npm collection is necessary. If needed, provision one approved compatible Node.js distribution including npm.';if($mode -eq 2){$hint='For preferred native npm collection, provision one approved compatible Node.js distribution including npm, or choose an alternative collection method.'};if($version -like '22.x*'){$hint+=' Consider patched Node.js 22.x, at least 22.12.0.'}}
  else{$necessity='Installed - review compatibility';$hint='Verify installed version and collector compatibility; no automatic installation recommended.'}
 }elseif($name -in @('Ruby','Bundler','Java JDK','Maven','Gradle','.NET SDK','Go','PHP','Composer','Poetry','Pipenv','Yarn')){
  $reason='This software may help Veracode identify the packages used by the repository. Check which version and build method apply.'
  $impact='Without this software, Veracode may not identify all required packages. Other scan methods may assess fewer components.'
  if($missing){$necessity='Needed to identify software dependencies';$hint='Review the version information and ask technical support if needed. Install only approved compatible software. The newest version may not work.'}
  else{$necessity='Installed - review compatibility';$hint='Check whether the installed version works with the repository and review scan results.'}
  if($name -in @('Ruby','Bundler')){$hint+=' Review Gemfile, Gemfile.lock and legacy gem constraints together; do not install obsolete runtimes without explicit approval.'}
 }elseif(!$missing -and $item.Status -eq 'Version indicators match'){$necessity='Version matches - verify scan results';$hint='No additional installation indicated by version evidence.'}
 elseif(!$missing){$necessity='Installed - review compatibility'}
 if(!$outside -and $item.Status -in @('Probe failed','Version mismatch / review')){$necessity='Review required';$hint='Resolve the failed version check or version mismatch before relying on this collection method.'}
 if($missing -and $name -in @('Ruby','Bundler') -and @($r.Rows|Where-Object Path -match 'Gemfile\.lock$').Count){$necessity='May need to install';$hint='Attempt Full SCA with existing lock evidence if authorized. Install compatible Ruby/Bundler only if collection gaps require them.';$impact='Native collection or analysis depth may be limited; verify results in Veracode.'}
 if(!$outside -and $item.MetadataOnly){$necessity='No installation recommended';$reason=$item.ManifestContentEvidence;$hint='Do not install solely for distribution metadata. Review actual scan coverage.';$impact='Manifest remains in discovery and collector evidence; coverage is not assumed.'}
 elseif($name -in @('PHP','Composer') -and $item.ManifestContentEvidence){$reason+=' '+$item.ManifestContentEvidence}
 $versionEvidence=if($item.Evidence){$item.Evidence}else{'No version information found'}
 $majorValues=@($v -split ';\s*' | ForEach-Object {if($name -eq 'Java JDK'){Get-JavaMajor $_}elseif($_ -match '^v?(\d+)(?:\.\d+){0,2}$'){$Matches[1]}} | Select-Object -Unique)
 if($name -eq 'Java JDK' -and $majorValues.Count -eq 1 -and $v -match '^1\.\d+(?:\.\d+)?$'){$version="Java $($majorValues[0]) (declared as $v)"}
 # Same-directory Maven and Gradle manifests may be alternative build paths, not proof of equivalence.
 if(!$outside -and $name -in @('Maven','Gradle')){
  $mavenDirs=@($r.Rows|Where-Object Path -match '(^|[\\/])pom\.xml$'|ForEach-Object {[IO.Path]::GetDirectoryName($_.Path)})
  $gradleDirs=@($r.Rows|Where-Object Path -match '(^|[\\/])build\.gradle(?:\.kts)?$'|ForEach-Object {[IO.Path]::GetDirectoryName($_.Path)})
  $shared=@($mavenDirs|Where-Object {$_ -in $gradleDirs})
  if($shared.Count){$ownDirs=if($name -eq 'Maven'){$mavenDirs}else{$gradleDirs};if($missing -and !@($ownDirs|Where-Object {$_ -notin $shared}).Count){$necessity='May need to install'};$reason+=' Maven and Gradle build files share a directory; they may be alternative build methods. Other modules may still need both.';$hint+=' Ask the software requestor which build method applies. Do not install both solely because both were detected.'}
 }
 if(!$outside -and (($name -eq 'Java JDK' -and @($majorValues|Where-Object {$_ -lt 11}).Count) -or ($name -eq 'Maven' -and $v -match '^3\.[0-5]\.') -or ($name -eq 'Gradle' -and $v -match '^[1-5]\.'))){$versionEvidence+=' Older version - check for security updates.';$hint+=' Older version referenced. Ask technical support to confirm security updates and compatibility before installing. Use an approved patched version where compatible; do not downgrade automatically.'}

 if($majorValues.Count -gt 1){$versionEvidence='Different version series found; review requirements and tested versions. '+$versionEvidence;$hint+=' Ask the software requestor which version applies; do not choose arbitrarily.'}
 if($version -eq 'Required version unknown'){$hint+=' If scanning fails, ask the software requestor for the compatible version.'}
 $item.OfficialDownload=Get-VersionDownload $name $v $item.OfficialDownload
 $item|Add-Member -NotePropertyMembers @{VersionEvidence=$versionEvidence;RecommendedVersion=$version;DisplayInstalled=$display;Necessity=$necessity;Scope=$readyScope.Text;Reason=$reason;CoverageImpact=$impact;ScopeAction=$hint} -Force
 return $item
}
# Vendor support matrix snapshot; only recognized evidence is evaluated. Not a collector test.
function Get-CollectionOptions($r){
 $catalog=@(
 @('pip','Python / pip','(?!)','No','Yes'),
 @('Pipenv','Pipenv|Python lock file','Pipfile\.lock$','Yes','Yes'),
 @('Poetry','Python lock file','poetry\.lock$','Yes','No'),
 @('npm','JavaScript / npm ecosystem','(package-lock\.json|npm-shrinkwrap\.json)$','Yes','Yes'),
 @('Yarn','JavaScript lock file','yarn\.lock$','Yes','Yes'),
 @('Maven','Maven','(?!)','No','Yes'),
 @('Gradle','Gradle','(?!)','No','Yes'),
 @('NuGet','NuGet','(packages\.lock\.json|project\.assets\.json)$','Yes','Yes'),
 @('Go modules','Go modules','go\.sum$','Yes','Yes'),
 @('Bundler','Bundler','Gemfile\.lock$','Yes','Yes'),
 @('Composer','Composer','composer\.lock$','Yes','No'),
 @('Cargo','Cargo','(?!)','Unverified','Unverified'),
 @('pnpm','JavaScript lock file','pnpm-lock\.yaml$','Unverified','Unverified'))
 foreach($c in $catalog){
  # Match exact basenames independently of discovery category; nested paths are supported.
  $locks=@($r.Rows|Where-Object {($_.Path -split '[\\/]')[-1] -match ('^(?:'+$c[2]+')$')}|Select-Object -ExpandProperty Path -Unique)
  $hits=@($r.Rows|Where-Object Category -match $c[1]);if(!$hits.Count -and !$locks.Count){continue}
  if($c[0] -eq 'Pipenv' -and !$locks.Count -and !@($hits|Where-Object {($_.Path -split '[\\/]')[-1] -eq 'Pipfile'}).Count){continue}
  if($c[0] -in @('Poetry','Yarn','pnpm') -and !$locks.Count){continue}
  $quick=if($c[3] -eq 'No'){'Not supported'}elseif($c[3] -eq 'Unverified'){'Support unverified'}elseif($locks.Count){'Candidate - verify coverage'}else{'Supported; lock evidence not detected'}
  [pscustomobject]@{Collector=$c[0];FullSCA=$(if($c[3] -eq 'Unverified'){'Unverified'}else{'Supported'});QuickSCA=$quick;VulnerableMethods=$c[4];LockEvidence=($locks -join '; ');Source='https://docs.veracode.com/r/Agent_Based_Scans'}
 }
}
function Get-QuickAlternativeGuidance($options){
 $rows=@($options | Where-Object { $null -ne $_ })
 $candidates=@($rows | Where-Object QuickSCA -eq 'Candidate - verify coverage')
 $unsupported=@($rows | Where-Object QuickSCA -eq 'Not supported')
 $other=@($rows | Where-Object QuickSCA -ne 'Candidate - verify coverage')
 if(!$rows.Count){return 'Quick SCA availability could not be determined. Ask the software requestor for a software component list (SBOM) or an existing SCA report.'}
 if($candidates.Count){
  $message='Quick SCA may be attempted for: '+(($candidates | ForEach-Object Collector) -join ', ')+'. It may assess fewer software components than Full SCA.'
  if($other.Count){$message+=' Other identified package types are not confirmed eligible: '+(($other | ForEach-Object Collector) -join ', ')+'. Ask the requestor for additional assessment evidence.'}
  return $message
 }
 if($unsupported.Count -eq $rows.Count){return ('Quick SCA is not supported for the identified package types: '+(($unsupported | ForEach-Object Collector) -join ', ')+'. Ask the software requestor for a software component list (SBOM) or an existing SCA report.')}
 return 'Quick SCA cannot proceed based on the dependency files identified. Required files may be missing or support may be unconfirmed. Ask the software requestor for additional assessment evidence.'
}
function Get-InstallHint($item){return $item.ScopeAction}
function Show-ReadinessDetails {
 $detailText.Clear();if(!$readyGrid.CurrentRow){return};$item=$readyGrid.CurrentRow.DataBoundItem;if(!$item){return}
 $detailText.Text="SOFTWARE: $($item.Tool)`r`nStatus: $($item.Status)`r`nScope: $($item.Scope)`r`nInstallation guidance: $($item.Necessity)`r`nWhy: $($item.Reason)`r`nEffect on assessment: $($item.CoverageImpact)`r`nVersion information found: $($item.ProjectVersion)`r`nInstalled: $($item.Installed)`r`nExecutable: $($item.Executable)`r`n`r`nVERSION EVIDENCE`r`n$($item.Evidence)`r`n`r`nMANIFESTS`r`n$($item.Manifest)`r`n`r`nACTION`r`n$(Get-InstallHint $item)`r`n$($item.OfficialDownload)"
}
$readyGrid.Add_CellContentClick({param($sender,$e) if($e.RowIndex -ge 0 -and $e.ColumnIndex -ge 0 -and $readyGrid.Columns[$e.ColumnIndex].Name -eq 'OfficialDownload'){Open-ReadinessDownload ([string]$readyGrid.Rows[$e.RowIndex].Cells[$e.ColumnIndex].Value)}})
$readyGrid.Add_SelectionChanged({Show-ReadinessDetails})
$readyGrid.Add_CellDoubleClick({param($sender,$e)
 if($e.RowIndex -lt 0 -or $e.RowIndex -ge $sender.Rows.Count){return}
 if($e.ColumnIndex -ge 0 -and $sender.Columns[$e.ColumnIndex].Name -eq 'OfficialDownload'){return}
 Show-AssessmentRecordDetails $sender.Rows[$e.RowIndex].DataBoundItem 'Software Details' 'Review evidence and install only approved compatible software when needed.'
})
# Open only URLs from the built-in tool catalog, never repository-provided links.
foreach($rt in @($actionText,$detailText)){$rt.Add_LinkClicked({param($sender,$e) $allowed=@($script:sections['Scan readiness']|ForEach-Object {$_.OfficialDownload});if($e.LinkText -in $allowed){if([Windows.Forms.MessageBox]::Show("Open official download page?`r`n$($e.LinkText)",'Confirm','YesNo') -eq 'Yes'){Start-Process $e.LinkText}}})}
function Reset-Readiness {$readyButton.Enabled=$false;$readyGrid.DataSource=$null;$readyNote.Text='Not assessed. Discover a repository.';$actionText.Text='Discover a repository. Approve local tools when prompted; refresh after environment changes.';$detailText.Clear();$readyScope.SelectedIndex=0}
Reset-Readiness
$readyScope.Add_SelectedIndexChanged({$readyGrid.DataSource=$null;$detailText.Clear();$actionText.Text='Recommendation mode changed. Reassess before using recommendations.';$readyNote.Text='Scope changed; assessment required.';if($script:sections){[void]$script:sections.Remove('Scan readiness');[void]$script:sections.Remove('Collection options');[void]$script:sections.Remove('Readiness summary')}})
function Invoke-ReadinessAssessment {
 if($script:readinessRunning -or $scanChoice.SelectedIndex -ne 1 -or !(Test-CurrentDiscovery) -or $script:scanProcess){return}
 $script:readinessRunning=$true
 $ownsActivity=!$script:busyOperation;if($ownsActivity){Start-DiscoveryActivity 'Assessing runtime and toolchain requirements...'}else{$script:progressState.Stage='Assessing runtime and toolchain requirements...'}
 [Windows.Forms.Application]::DoEvents()
 try{
 if($scanChoice.SelectedIndex -eq 0){return}
 if(!$script:result){throw 'Discover repository first.'};if($readyScope.SelectedIndex -eq 1 -and !@($script:result.Rows|Where-Object Category -eq 'Python / pip').Count){throw 'No pip manifest detected; select all ecosystems.'};if($script:scanProcess -and !$script:scanProcess.HasExited){throw 'Wait until scan completes.'}
 $readyButton.Enabled=$false;[void]$script:sections.Remove('Collection options');[void]$script:sections.Remove('Readiness summary');[void]$script:sections.Remove('Scan readiness');$readyGrid.DataSource=$null;$readyNote.Text='Checking installed software...';$readyNote.Refresh();$actionText.Clear();$script:sections['Scan readiness']=@(Get-Readiness $script:result | ForEach-Object {Add-ScopeGuidance $_ $readyScope.SelectedIndex $script:result})
 $rows=@($script:sections['Scan readiness']);Set-Grid 'Scan readiness' $rows
 $requiredCount=@($rows|Where-Object {$_.Necessity -match '^Needed (for|to)'}).Count
 $conditionalCount=@($rows|Where-Object Necessity -eq 'May need to install').Count;$outsideCount=@($rows|Where-Object Necessity -eq 'Outside selected scope').Count
 $readyNote.Text="Software identified: $($rows.Count) | Missing software for dependency checks: $requiredCount | May need installation: $conditionalCount | Outside scope: $outsideCount. Advisory only."
 $active=@($rows|Where-Object Necessity -ne 'Outside selected scope')
 $blocking=@($active|Where-Object {$_.Necessity -match '^Needed (for|to)' -or $_.Status -in @('Probe failed','Version mismatch / review')})
 $uncertain=@($active|Where-Object {$_.Necessity -eq 'Review required' -or $_.Status -in @('Review required','Detected / review')})
 $missing=@($active|Where-Object Status -eq 'Missing / review')
 $mandatory=@($active|Where-Object {$_.Necessity -match '^Needed (for|to)'})
 $otherEvidence=@($script:result.Rows|Where-Object {$_.Category -match 'bundled|container|binary|install'})
 $overall='Ready to attempt scan';$proceed='Evaluated version indicators match. You may attempt SCA in an approved scanning environment; coverage is unverified.'
 if($blocking.Count){$overall=if($missing.Count){'Missing software detected; review required'}else{'Software review required'};$proceed='Review missing software and version warnings. You may still be able to run Full SCA.'}
 elseif($missing.Count -and @($missing|Where-Object Necessity -ne 'No installation recommended').Count){$overall='Missing software detected';$proceed='Review missing software. Install only approved software needed to complete the assessment.'}
 elseif(!$active.Count){$overall='Unable to determine';$proceed='Complete approved version checks and review unresolved tool or collector requirements before deciding whether to scan.'}
 elseif($conditionalCount -or $uncertain.Count -or $outsideCount -or $otherEvidence.Count){$overall='Ready with conditions';$proceed='You may attempt SCA after reviewing the conditions below. Successful collection and coverage are not assured.'}
 $install='No additional installation recommended at this time. Scan success is not guaranteed.'
 if($mandatory.Count){$install='Software to review before scanning: '+(($mandatory|ForEach-Object {"$($_.Tool) ($($_.RecommendedVersion))"}) -join '; ')+'. Install only department-approved software. Python/pip and Node.js/npm normally share an installation.'}
 elseif(@($missing|Where-Object Necessity -ne 'No installation recommended').Count){$install='No mandatory installation established. Review missing tools before installing: '+(($missing|Where-Object Necessity -ne 'No installation recommended'|ForEach-Object {"$($_.Tool) ($($_.RecommendedVersion))"}) -join '; ')+'.'}
 if($overall -eq 'Unable to determine'){$install='Installation guidance is not fully established. '+$install}
 $limits='The utility has not tested whether the software can be prepared for scanning. Review the actual list of assessed components in Veracode.'
 if($conditionalCount){$limits+=' Missing optional software may limit the assessment: '+(($active|Where-Object Necessity -eq 'May need to install'|ForEach-Object Tool) -join ', ')+'.'}
 if($outsideCount){$limits+=' Other ecosystems are outside this recommendation mode, not excluded from the actual scan.'}
 if($otherEvidence.Count){$limits+=' Review container, bundled component and installation evidence separately where applicable.'}
 $options=@(Get-CollectionOptions $script:result)
 $script:sections['Collection options']=$options
 $quickText=Get-QuickAlternativeGuidance $options
 $script:sections['Readiness summary']=@([pscustomobject]@{OverallStatus=$overall;QuickReadiness=$quickText;RecommendationMode=$readyScope.Text;Proceed=$proceed;Installation=$install;Limitations=$limits;VersionChecks=$true;VersionCheckPolicy='Session-approved local tools only; skipped checks remain unverified';AssessedAt=(Get-Date -Format o)})
 $readyNote.Text="Overall: $overall | Software identified: $($rows.Count) | Missing software for dependency checks: $requiredCount | May need to install: $conditionalCount"
 $lines=@("FULL SCA READINESS: $overall",$proceed,'','INSTALLATION',$install,'','WHAT SHOULD I DO?','1. Review the software list; double-click a row for evidence and official download information.','2. If permitted, attempt Full SCA in a department-approved isolated assessment environment.','3. If the scan fails or some software was not assessed, review the recommended actions in Scan Results.','4. Install only approved compatible software needed to resolve the problem.','5. Click Refresh Software Readiness and run Full SCA again as needed.','','NEED ASSISTANCE?','Contact technical support or the software requestor if you cannot resolve the problem.','',"ALTERNATIVE ASSESSMENT: $quickText",'', 'Detailed tool evidence and discovery findings are retained in HTML report. Double-click a software row for details.')
 $actionText.Text=($lines -join "`r`n");Show-ReadinessDetails
 }catch{$readyNote.Text="Assessment failed: $($_.Exception.Message)";$actionText.Text='Unable to determine readiness. Reassess after resolving the error.';if($script:sections){[void]$script:sections.Remove('Collection options');[void]$script:sections.Remove('Readiness summary');[void]$script:sections.Remove('Scan readiness')};$readyGrid.DataSource=$null}finally{$script:readinessRunning=$false;if($ownsActivity){Stop-DiscoveryActivity};$readyButton.Enabled=($scanChoice.SelectedIndex -eq 1 -and $null -ne $script:result -and !$script:scanProcess)}
}
$readyButton.Add_Click({Invoke-ReadinessAssessment})

# Simplified navigation: retain detached evidence controls for legacy export handlers.
$readyPage.Text='Scan Readiness';$configPage.Text='Veracode Configuration';$scanPage.Text='Scan Execution';$resultsPage.Text='Scan Results'
# Rebuild visible navigation explicitly; avoid removing and reinserting a live selected page.
$aboutPage=New-Object Windows.Forms.TabPage;$aboutPage.Text='About && Assessment Scope'
$aboutPanel=New-Object Windows.Forms.FlowLayoutPanel;$aboutPanel.Dock='Fill';$aboutPanel.FlowDirection='TopDown';$aboutPanel.WrapContents=$false;$aboutPanel.AutoScroll=$true;$aboutPanel.Padding=New-Object Windows.Forms.Padding(12);$aboutPage.Controls.Add($aboutPanel)
foreach($line in @('ISO Third-Party Software Assessment | v2.40.2','Repository SCA: Quick Scan or Full Scan of a repository. SBOM SCA: Quick Scan via the SCA agent, or direct REST API submission. All three agent methods check the detected agent version before scanning; REST API does not use the local agent. An accepted version is not a guarantee of scan coverage or bootstrap integrity. Published engine releases are checked against the reference when the utility starts and hourly while idle; release alerts do not download or execute the agent, change the reference, or block scans.','Assessment results do not establish complete coverage or security approval.','Application diagnostics: enabled by default; local per-session logs; 60-second heartbeat.','Retention: 30 days / 50 MB target at startup; active logs are preserved.','Export HTML before resetting an assessment.')){
 $label=New-Object Windows.Forms.Label;$label.AutoSize=$true;$label.MaximumSize=New-Object Drawing.Size(720,0);$label.Text=$line;$aboutPanel.Controls.Add($label)
}
$aboutButtons=New-Object Windows.Forms.FlowLayoutPanel;$aboutButtons.AutoSize=$true;$aboutButtons.AutoSizeMode='GrowAndShrink';$aboutButtons.WrapContents=$true;$aboutButtons.FlowDirection='LeftToRight';$aboutPanel.Controls.Add($aboutButtons)
$aboutPanel.Add_SizeChanged({$aboutButtons.MaximumSize=New-Object Drawing.Size(([Math]::Max(200,$aboutPanel.ClientSize.Width-40)),0)})
$openDiagFolder=New-Object Windows.Forms.Button;$openDiagFolder.AutoSize=$true;$openDiagFolder.Text='Open Diagnostic Folder';$aboutButtons.Controls.Add($openDiagFolder);$openDiagFolder.Add_Click({Open-AppDiagnostic -Folder})
$openDiagFile=New-Object Windows.Forms.Button;$openDiagFile.AutoSize=$true;$openDiagFile.Text='Open Current Log';$aboutButtons.Controls.Add($openDiagFile);$openDiagFile.Add_Click({Open-AppDiagnostic})
$tabs.SuspendLayout()
try {
 $tabs.TabPages.Clear()
 [void]$tabs.TabPages.Add($readyPage)
 [void]$tabs.TabPages.Add($configPage)
 [void]$tabs.TabPages.Add($scanPage)
 [void]$tabs.TabPages.Add($resultsPage)
 [void]$tabs.TabPages.Add($aboutPage)
 $tabs.SelectedTab=$scanPage
 if($tabs.TabPages.Count -ne 5 -or -not [object]::ReferenceEquals($tabs.TabPages[0],$readyPage)){throw 'Navigation initialization failed: Scan Readiness is missing.'}
} finally {$tabs.ResumeLayout($true)}
# Compact readiness header and adjustable results/recommendations area.
$readyLayout.Controls.Remove($scopeBar)
$readyLayout.Controls.Remove($readyHeader);$readyLayout.Controls.Remove($readyBar)
$readyLayout.Controls.Remove($readyNote);$readyLayout.Controls.Remove($readyGrid)
$readyLayout.Controls.Remove($readyDetails);$actionPage.Controls.Remove($actionText)
$readyLayout.RowStyles.Clear();$readyLayout.RowCount=3
[void]$readyLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::AutoSize)))
[void]$readyLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::AutoSize)))
[void]$readyLayout.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::Percent,100)))
$readyBar.AutoSize=$true;$readyBar.AutoSizeMode='GrowAndShrink';$readyBar.Dock='Fill'
$readyHeader.AutoSize=$true;$readyHeader.Dock='None';$readyBar.Controls.Add($readyHeader);$readyBar.Controls.SetChildIndex($readyHeader,0)
$readyLayout.Controls.Add($readyBar,0,0)
$readyNote.AutoSize=$true;$readyLayout.Controls.Add($readyNote,0,1)
$readySplit=New-Object Windows.Forms.SplitContainer;$readySplit.Dock='Fill';$readySplit.Orientation='Horizontal';$readySplit.Size=New-Object Drawing.Size(800,400);$readySplit.Panel1MinSize=60;$readySplit.Panel2MinSize=60;$readySplit.SplitterWidth=6;$readySplit.SplitterDistance=256
$readySplit.Panel1.Controls.Add($readyGrid);$readySplit.Panel2.Controls.Add($actionText);$readyLayout.Controls.Add($readySplit,0,2)
$script:readySplitInitialized=$false
$readySplit.Add_Layout({param($sender,$e)
 if(!$script:readySplitInitialized -and $sender.Visible -and !$sender.Panel1Collapsed -and $sender.ClientSize.Height -ge 200){
  $available=$sender.ClientSize.Height-$sender.SplitterWidth
  $distance=[int][math]::Round($available*0.65)
  $distance=[math]::Max($sender.Panel1MinSize,[math]::Min($distance,$available-$sender.Panel2MinSize))
  $script:readySplitInitialized=$true;$sender.SplitterDistance=$distance
 }
})
$qualityPanel=New-Object Windows.Forms.Panel;$qualityPanel.Dock='Fill';$qualityPanel.Visible=$false;$readyPage.Controls.Add($qualityPanel)
$qualityText=New-Object Windows.Forms.TextBox;$qualityText.Multiline=$true;$qualityText.ReadOnly=$true;$qualityText.ScrollBars='Both';$qualityText.WordWrap=$true;$qualityText.Dock='Fill';$qualityText.Text='No SBOM file selected.';$qualityPanel.Controls.Add($qualityText)
$qualityBar=New-Object Windows.Forms.FlowLayoutPanel;$qualityBar.Dock='Top';$qualityBar.Height=44;$qualityPanel.Controls.Add($qualityBar)
$copyQuality=New-Object Windows.Forms.Button;$copyQuality.Text='Copy Recommendations';$copyQuality.AutoSize=$true;$qualityBar.Controls.Add($copyQuality)
$copyQuality.Add_Click({if($script:quality){try{[Windows.Forms.Clipboard]::SetText(($script:quality.Recommendations -join "`r`n"))}catch{[void][Windows.Forms.MessageBox]::Show('Clipboard unavailable. Select and copy the recommendations manually.')}}})
$resultTabs.Visible=$false
$resultBrief=New-Object Windows.Forms.TextBox;$resultBrief.Multiline=$true;$resultBrief.ReadOnly=$true;$resultBrief.ScrollBars='Vertical';$resultBrief.Dock='Fill';$resultsPage.Controls.Add($resultBrief);$resultBrief.BringToFront()
$logButton=New-Object Windows.Forms.Button;$logButton.Text='Open diagnostic logs';$logButton.AutoSize=$true;$logButton.Enabled=$false;$aboutButtons.Controls.Add($logButton);$logButton.Text='Open Scan Evidence'
$logButton.Add_Click({if($script:logFolder -and (Test-Path -LiteralPath $script:logFolder -PathType Container)){Start-Process explorer.exe -ArgumentList ('"'+$script:logFolder+'"')}else{[void][Windows.Forms.MessageBox]::Show('No scan log folder available.')}})
function SbomHex([byte[]]$Bytes) { [BitConverter]::ToString($Bytes).Replace('-','').ToLowerInvariant() }
function SbomMac([byte[]]$Key,[byte[]]$Data) {
    $h = New-Object System.Security.Cryptography.HMACSHA256
    try { $h.Key = $Key; return ,($h.ComputeHash($Data)) } finally { $h.Dispose() }
}
function New-SbomAuth([string]$Id,[string]$Secret,[uri]$Uri,[string]$Method) {
    if ($Id -notmatch '^[0-9a-fA-F]{32}$' -or $Secret -notmatch '^[0-9a-fA-F]{128}$') { throw 'Expected US Commercial HMAC ID (32 hex) and key (128 hex).' }
    $Id=$Id.ToLowerInvariant()
    $key = [byte[]]::new($Secret.Length/2)
    for ($i=0;$i -lt $key.Length;$i++) { $key[$i]=[Convert]::ToByte($Secret.Substring(2*$i,2),16) }
    $nonce=[byte[]]::new(16); $rng=[Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($nonce) } finally { $rng.Dispose() }
    $ts=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds().ToString([Globalization.CultureInfo]::InvariantCulture)
    $enc=[Text.Encoding]::UTF8
    try {
        $k1=SbomMac $key $nonce
        $k2=SbomMac $k1 ($enc.GetBytes($ts))
        $k3=SbomMac $k2 ($enc.GetBytes('vcode_request_version_1'))
        $data="id=$Id&host=$($Uri.Host.ToLowerInvariant())&url=$($Uri.PathAndQuery)&method=$($Method.ToUpperInvariant())"
        $sig=SbomHex (SbomMac $k3 ($enc.GetBytes($data)))
        return "VERACODE-HMAC-SHA-256 id=$Id,ts=$ts,nonce=$(SbomHex $nonce),sig=$sig"
    } finally { foreach($b in @($key,$k1,$k2,$k3)) { if($b -is [byte[]]){[Array]::Clear($b,0,$b.Length)} } }
}
function Get-Components($Nodes) {
    foreach($n in $Nodes) { if($null -ne $n){ $n; if($n.components){Get-Components $n.components} } }
}
function Get-SbomRows($doc,$format){
 if($format -eq 'CycloneDX'){$nodes=@(Get-Components $doc.components)}else{$nodes=@($doc.packages|Where-Object {$_})}
 foreach($n in $nodes){
  if($format -eq 'CycloneDX'){$ref=[string]$n.'bom-ref';$ver=[string]$n.version;$purl=[string]$n.purl;$lic=(@($n.licenses|ForEach-Object {if($_.expression){$_.expression}elseif($_.license.id){$_.license.id}else{$_.license.name}})|Where-Object {$_}) -join '; '}
  else{$ref=[string]$n.SPDXID;$ver=[string]$n.versionInfo;$purl=(@($n.externalRefs|Where-Object referenceType -eq 'purl'|Select-Object -ExpandProperty referenceLocator) -join '; ');$lic=(@($n.licenseConcluded,$n.licenseDeclared)|Where-Object {$_ -and $_ -notin @('NONE','NOASSERTION')}|Select-Object -Unique) -join '; '}
  [pscustomobject]@{Reference=$ref;Name=[string]$n.name;Version=$ver;PURL=$purl;License=$lic}
 }
}
function Get-SbomVersionSpecificity([string]$version){
 $v=$version.Trim()
 if(!$v -or $v -in @('NONE','NOASSERTION','UNKNOWN')){return 'Missing or unknown'}
 if($v -match '^(main|master|latest|HEAD|develop)$' -or $v -match 'SNAPSHOT$' -or $v -match '^[~^<>!=*\[\(]' -or $v -match '(^|\.)[xX*]($|\.)' -or $v -match '\|\||\s+-\s+') {return 'Potentially non-specific'}
 return 'Not flagged'
}
function Get-SbomVersionInterpretation([string]$version,[string]$purl){
 $v=$version.Trim();$eco='';if($purl -match '^pkg:([a-z][a-z0-9.+-]*)/'){$eco=$Matches[1].ToLowerInvariant()}
 if((Get-SbomVersionSpecificity $v) -eq 'Missing or unknown'){return 'Version not provided or unknown'}
 if(!$eco){return 'Unable to interpret - ecosystem unknown'}
 if($v -match '^(main|master|latest|HEAD|develop)$'){return 'Moving reference or tag; resolved version unknown'}
 if($eco -eq 'npm'){
  if($v -eq '*'){return 'Any ordinary release version'}
  if($v -match '^([~^])(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$'){
   $op=$Matches[1];$a=[long]$Matches[2];$b=[long]$Matches[3];$c=[long]$Matches[4]
   $upper=if($op -eq '~'){"$a.$($b+1).0"}elseif($a -gt 0){"$($a+1).0.0"}elseif($b -gt 0){"0.$($b+1).0"}else{"0.0.$($c+1)"}
   return ">= $a.$b.$c and < $upper (ordinary releases)"
  }
  if($v -match '^(0|[1-9][0-9]{0,8})\.[xX*]$'){ $a=[long]$Matches[1];return ">= $a.0.0 and < $($a+1).0.0 (ordinary releases)" }
  if($v -match '^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.[xX*]$'){ $a=[long]$Matches[1];$b=[long]$Matches[2];return ">= $a.$b.0 and < $a.$($b+1).0 (ordinary releases)" }
  if($v -match '^(>=|<=|>|<|=)?\s*((?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*))$'){if(!$Matches[1] -or $Matches[1] -eq '='){return ('Exact declaration: '+$Matches[2])};return ($Matches[1]+' '+$Matches[2]+' (ordinary releases)')}
 }
 if($eco -eq 'pypi'){
  if($v -match '^~=(\d{1,9})\.(\d{1,9})(?:\.(\d{1,9}))?$'){ $a=[long]$Matches[1];$b=[long]$Matches[2];$upper=if($Matches[3]){"$a.$($b+1)"}else{"$($a+1).0"};return ('>= '+$v.Substring(2)+' and < '+$upper+' (ordinary releases)') }
  if($v -match '^==(\d+(?:\.\d+)*)\.\*$'){return ('Versions matching '+$Matches[1]+' series')}
  if($v -match '^==([0-9]+(?:\.[0-9]+)+)$'){return ('Exact declaration: '+$Matches[1])}
 }
 if($eco -in @('maven','nuget')){
  if($v -match '^\[([0-9]+(?:\.[0-9]+)*)\]$'){return ('Exact declaration: '+$Matches[1])}
  if($v -match '^([\[(])([0-9]+(?:\.[0-9]+)*),\s*([0-9]+(?:\.[0-9]+)*)([\])])$'){ $lo=if($Matches[1] -eq '['){'inclusive'}else{'exclusive'};$hi=if($Matches[4] -eq ']'){'inclusive'}else{'exclusive'};return "$($Matches[2]) ($lo) to $($Matches[3]) ($hi)" }
  if($eco -eq 'nuget' -and $v -match '^\d+(?:\.\d+)+$'){return 'Bare NuGet version: minimum in dependency constraints; resolved version not established'}
 }
 if($eco -in @('npm','pypi','maven','golang') -and $v -match '^v?\d+(?:\.\d+){1,3}$'){return ('Specific version declaration: '+$v)}
 return 'Unable to interpret reliably - review ecosystem syntax'
}
# Agent compatibility checks are heuristics, not full specification validation.
function Get-SbomAgentReadiness($doc,[string]$format){
 $checks=@();$notes=@()
 if($format -eq 'CycloneDX'){
  $root=$doc.metadata.component;$rootRef=[string]$root.'bom-ref';$rootPurl=[string]$root.purl
  $rootLinks=@($doc.dependencies|Where-Object {$rootRef -and $_.ref -ceq $rootRef})
  $checks+= [pscustomobject]@{Check='Agent: metadata root component';Result=$(if($root -and $root.name){'Present'}else{'Missing or unnamed'})}
  $checks+= [pscustomobject]@{Check='Agent: root PURL';Result=$(if($rootPurl -match '^pkg:[a-z][a-z0-9.+-]*/[^\s]+$'){'Present (basic syntax only)'}else{'Missing or suspect - graph creation may fail'})}
  $checks+= [pscustomobject]@{Check='Agent: root dependency reference';Result=$(if($rootLinks.Count -eq 1){'One matching dependency record'}else{'Missing or ambiguous'})}
  if(!$root -or !$root.name -or $rootPurl -notmatch '^pkg:[a-z][a-z0-9.+-]*/[^\s]+$' -or $rootLinks.Count -ne 1){$notes+='Agent compatibility: request a provider-generated CycloneDX with a metadata root, valid root PURL and consistent dependency references. Missing root PURL caused a graph failure in our v3.8.128 test; it is not universally required by CycloneDX. No identifiers will be fabricated.'}
 }else{
  $roots=@($doc.documentDescribes|Where-Object {$_})
  $documentId=[string]$doc.SPDXID
  foreach($rel in @($doc.relationships|Where-Object {$_})){
   if($documentId -and $rel.relationshipType -eq 'DESCRIBES' -and $rel.spdxElementId -ceq $documentId){$roots+= [string]$rel.relatedSpdxElement}
   if($documentId -and $rel.relationshipType -eq 'DESCRIBED_BY' -and $rel.relatedSpdxElement -ceq $documentId){$roots+= [string]$rel.spdxElementId}
  }
  $roots=@($roots|Where-Object {$_}|Select-Object -Unique)
  $found=@($doc.packages|Where-Object {$_.SPDXID -cin $roots})
  $checks+= [pscustomobject]@{Check='Agent: SPDX described package';Result=$(if($found.Count){'Identified in documentDescribes or DESCRIBES relationships'}else{'Not identified - graph creation may fail'})}
  if(!$found.Count){$notes+='Agent compatibility: request SPDX with a described root package and consistent relationships. Other root inference may be possible; this check is advisory.'}
 }
 [pscustomobject]@{Metrics=$checks;Recommendations=$notes}
}
function Get-SbomQuality($doc,$format,$version,$name,$release){
 $rows=@(Get-SbomRows $doc $format);$total=$rows.Count
 $missingNames=@($rows|Where-Object {[string]::IsNullOrWhiteSpace($_.Name)}).Count
 $missingVersions=@($rows|Where-Object {[string]::IsNullOrWhiteSpace($_.Version) -or $_.Version -in @('NONE','NOASSERTION','UNKNOWN')}).Count
 $nonSpecific=@($rows|Where-Object {(Get-SbomVersionSpecificity $_.Version) -eq 'Potentially non-specific'}).Count
 $missingPurl=@($rows|Where-Object {!$_.PURL}).Count
 $suspectPurl=@($rows|Where-Object {$_.PURL -and $_.PURL -notmatch '^pkg:[a-z][a-z0-9.+-]*/[^\s]+$'}).Count
 $missingLicense=@($rows|Where-Object {!$_.License -or $_.License -in @('NONE','NOASSERTION')}).Count
 if($format -eq 'SPDX'){$relations=@($doc.relationships|Where-Object {$_}).Count;$tools=(@($doc.creationInfo.creators) -join '; ');$date=$doc.creationInfo.created;$root=@($doc.packages|Where-Object {$_.SPDXID -in @($doc.documentDescribes)})|Select-Object -First 1;if($root){$name=$root.name;$release=$root.versionInfo}}else{$relations=@($doc.dependencies|Where-Object {$_}).Count;$tools=(@($doc.metadata.tools|ForEach-Object {($_.vendor+' '+$_.name+' '+$_.version).Trim()}) -join '; ');$date=$doc.metadata.timestamp}
 $classification=if($missingNames -eq $total -or $missingVersions -eq $total){'Insufficient SBOM information'}elseif($missingNames -or $missingVersions -or $nonSpecific -or $missingPurl -or $suspectPurl -or $missingLicense -or !$relations -or !$release -or $release -match '^(main|master|latest|HEAD|develop|Unable to determine)$'){'Improved SBOM recommended'}else{'Basic quality checks passed'}
 $metrics=@([pscustomobject]@{Check='Quality classification';Result=$classification},[pscustomobject]@{Check='Format';Result="$format $version"},[pscustomobject]@{Check='Inventory entries (may include root)';Result=$total},[pscustomobject]@{Check='Names populated';Result="$($total-$missingNames) / $total"},[pscustomobject]@{Check='Versions populated';Result="$($total-$missingVersions) / $total"},[pscustomobject]@{Check='Potentially non-specific versions';Result=$nonSpecific},[pscustomobject]@{Check='PURLs populated';Result="$($total-$missingPurl) / $total"},[pscustomobject]@{Check='Suspect PURL syntax (basic check only)';Result=$suspectPurl},[pscustomobject]@{Check='License metadata available';Result="$($total-$missingLicense) / $total"},[pscustomobject]@{Check='Relationship records';Result=$relations},[pscustomobject]@{Check='Transitive dependency completeness';Result='Unverified'},[pscustomobject]@{Check='Declared target';Result="$name $release"},[pscustomobject]@{Check='Declared generation tool / creator';Result=$(if($tools.Trim()){$tools}else{'Unavailable'})},[pscustomobject]@{Check='Declared generation date';Result=$(if($date){$date}else{'Unavailable'})})
 $rec=@('Request an SBOM generated from resolved dependencies for the exact deployed release or commit. Include direct and transitive dependencies; confirm scope and provenance.','CycloneDX and SPDX JSON are supported for vulnerability parsing. Quality checks do not establish vulnerability matching or completeness.')
 if($missingNames -or $missingVersions -or $nonSpecific){$rec+="Supply exact component names and versions: $missingNames missing names, $missingVersions missing versions, $nonSpecific potentially non-specific versions."}
 if($missingPurl -or $suspectPurl){$rec+="Supply valid PURLs: $missingPurl missing, $suspectPurl suspect syntax."}
 if($missingLicense){$rec+="Supply available license metadata for $missingLicense entries without it."}
 $map=[ordered]@{maven='CycloneDX Maven or Gradle plugin, depending on build system';npm='CycloneDX npm';pypi='CycloneDX Python';nuget='CycloneDX .NET';golang='CycloneDX Go';oci='Syft for container images';docker='Syft for container images'}
 foreach($key in $map.Keys){if(@($rows|Where-Object {$_.PURL -match ('^pkg:'+$key+'/')}).Count){$rec+="Detected $key ecosystem: ask the provider to consider $($map[$key])."}}
 $rec+='ISO should not download or execute generation tools on the assessment workstation as part of this function. A valid incomplete SBOM may still be submitted with limitations.'
 [pscustomobject]@{Metrics=$metrics;Recommendations=$rec}
}

function Test-HmacConnection {
 $client=$null;$handler=$null;$request=$null;$response=$null;$auth=$null
 try{
  Add-Type -AssemblyName System.Net.Http
  $uri=[uri]'https://api.veracode.com/api/authn/v2/users/self'
  $auth=New-SbomAuth $hmacId.Text.Trim() $hmacSecret.Text.Trim() $uri 'GET'
  $handler=New-Object Net.Http.HttpClientHandler;$handler.AllowAutoRedirect=$false;$handler.UseCookies=$false
  [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12
  $client=[Net.Http.HttpClient]::new($handler);$client.Timeout=[TimeSpan]::FromSeconds(30)
  $request=[Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Get,$uri);[void]$request.Headers.TryAddWithoutValidation('Authorization',$auth)
  $configStatus.Text='Testing HMAC connection...';$form.Refresh()
  $response=$client.SendAsync($request).GetAwaiter().GetResult();$code=[int]$response.StatusCode
  $configStatus.Text=if($response.IsSuccessStatusCode){"HMAC identity endpoint succeeded (HTTP $code). SBOM permission not verified."}else{"Identity endpoint returned HTTP $code. Check credentials, permissions or endpoint availability; SBOM permission not verified."}
 }catch{$configStatus.Text='Connection test failed. Check credential format, network and clock.'}
 finally{$auth=$null;if($response){$response.Dispose()};if($request){$request.Dispose()};if($client){$client.Dispose()}elseif($handler){$handler.Dispose()}}
}
function Invoke-SbomRestScan {
 if([Windows.Forms.MessageBox]::Show(('Submit the entire selected SBOM to Veracode US Commercial? Confirm authorized disclosure and review of SBOM quality limitations. '+$(if($script:quality){$script:quality.Metrics[0].Result}else{'Quality unavailable'})),'SBOM REST API','YesNo','Warning') -ne 'Yes'){return}
 $id=$hmacId.Text.Trim();$secret=$hmacSecret.Text.Trim()
 if($id -notmatch '^[0-9a-fA-F]{32}$' -or $secret -notmatch '^[0-9a-fA-F]{128}$'){[void][Windows.Forms.MessageBox]::Show('Enter valid HMAC credentials in Veracode Configuration.','SBOM REST API');$tabs.SelectedTab=$configPage;return}
 $script:busyOperation=$true;$form.Enabled=$false;$script:exported=$false;$script:scanRecords=@();$script:logFolder=$null;$logButton.Enabled=$false;$resultBrief.Clear();$scanOutput.Clear();$resultStatus.Text='SBOM request in progress';$scanStatus.Text='Submitting SBOM (up to five minutes)';$status.Text=$scanStatus.Text;$form.Refresh()
 foreach($key in @('SCA summary','SCA vulnerabilities','SCA outdated libraries','SCA collectors','SCA warnings','SBOM Components','SBOM evidence','Post-scan guidance')){[void]$script:sections.Remove($key);if($grids.ContainsKey($key)){Set-Grid $key @()}}
 $state='Not completed';$http='Not received';$dir=$null;$auth=$null;$client=$null;$handler=$null;$request=$null;$response=$null;$multipart=$null;$stage='Input integrity';$message='';$started=Get-Date;$responseHash='Not available'
 try{
  $bytes=[IO.File]::ReadAllBytes($script:sbom.Copy);if($bytes.Length -gt 20MB -or (Get-FileHash -LiteralPath $script:sbom.Copy -Algorithm SHA256).Hash -ne $script:sbom.Hash){throw 'Working SBOM changed; import again.'}
  $stage='Credential format / signature';Add-Type -AssemblyName System.Net.Http;$uri=[uri]'https://api.veracode.com/srcclr/sbom/v1/manage/scan';$auth=New-SbomAuth $id $secret $uri 'POST'
  $stage='Evidence preparation';$dir=Join-Path (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'ISO-SBOM-API-Evidence') ((Get-Date -Format 'yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($dir);[IO.File]::WriteAllBytes((Join-Path $dir 'original-sbom.json'),$bytes);$script:logFolder=$dir
  $stage='Transport';$handler=New-Object Net.Http.HttpClientHandler;$handler.AllowAutoRedirect=$false;$handler.UseCookies=$false;[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12;$client=[Net.Http.HttpClient]::new($handler);$client.Timeout=[TimeSpan]::FromMinutes(5)
  $multipart=[Net.Http.MultipartFormDataContent]::new();$part=[Net.Http.ByteArrayContent]::new($bytes);$part.Headers.ContentType=[Net.Http.Headers.MediaTypeHeaderValue]::new('application/json');$uploadName=if($script:sbom.Format -eq 'SPDX'){'input-spdx.json'}else{'input-bom.json'};$multipart.Add($part,'sbom-file',$uploadName);$request=[Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Post,$uri);$request.Content=$multipart;[void]$request.Headers.TryAddWithoutValidation('Authorization',$auth);$request.Headers.Accept.ParseAdd('application/json')
  $response=$client.SendAsync($request).GetAwaiter().GetResult();$http=[int]$response.StatusCode;$body=$response.Content.ReadAsStringAsync().GetAwaiter().GetResult();foreach($value in @($secret,$auth,$id)){if($value){$body=$body.Replace($value,'[REDACTED]')}}
  $stage='Response evidence';$responsePath=Join-Path $dir 'response.txt';[IO.File]::WriteAllText($responsePath,$body,[Text.UTF8Encoding]::new($false));$responseHash=(Get-FileHash -LiteralPath $responsePath -Algorithm SHA256).Hash
  if(!$response.IsSuccessStatusCode){$stage="HTTP $http";throw 'API rejected request'}
  $stage='Response parsing';$doc=ConvertFrom-Json -InputObject $body -ErrorAction Stop;$format=$script:sbom.Format
  if(($format -eq 'CycloneDX' -and $doc.bomFormat -ne 'CycloneDX') -or ($format -eq 'SPDX' -and !$doc.spdxVersion)){throw 'Unexpected response format'}
  [IO.File]::WriteAllText((Join-Path $dir 'response.json'),$body,[Text.UTF8Encoding]::new($false))
  $original=@(Get-SbomRows $script:sbom.Document $format);$returned=@(Get-SbomRows $doc $format);if(!$returned.Count){throw 'No returned inventory'}
  $issues=@();foreach($v in @($doc.vulnerabilities|Where-Object {$_})){ $rating=$v.ratings|Where-Object {$_.source.name -eq 'Veracode Vulnerability Database'}|Select-Object -First 1;foreach($affect in @($v.affects|Where-Object {$_})){ $issues+=[pscustomobject]@{Reference=[string]$affect.ref;CVE=$v.id;Severity=$(if($rating){$rating.severity}else{'Unknown'});Score=$(if($null -ne $rating.score){([double]$rating.score).ToString('F1',[Globalization.CultureInfo]::InvariantCulture)}else{'Unavailable'});ScoreSource='Veracode Vulnerability Database';CWE=($v.cwes -join ', ');Recommendation=$v.recommendation;Description=$v.description;Source=$v.source.url}}}
  $parseFailures=0
  if($format -eq 'SPDX'){
   foreach($pkg in @($doc.packages|Where-Object {$_})){
    foreach($ext in @($pkg.externalRefs|Where-Object {$_.referenceCategory -eq 'SECURITY' -and $_.referenceType -eq 'advisory'})){
     try{
      $v=ConvertFrom-Json -InputObject ([string]$ext.comment) -ErrorAction Stop
      if(!$v.id -or !$pkg.SPDXID){throw 'Missing advisory or component identity'}
      $rating=$v.severity|Where-Object {$_.type -in @('CVSS_V3','CVSS_V4')}|Select-Object -First 1
      $score=0.0;$scoreText='Unavailable';$severity='Unknown';$scoreSource='Unavailable'
      if($rating -and [double]::TryParse([string]$rating.score,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$score) -and $score -ge 0 -and $score -le 10){
       $scoreText=$score.ToString('F1',[Globalization.CultureInfo]::InvariantCulture);$scoreSource=[string]$rating.type
       $severity=if($score -ge 9){'Critical'}elseif($score -ge 7){'High'}elseif($score -ge 4){'Medium'}elseif($score -gt 0){'Low'}else{'None'}
      }
      $purls=@($pkg.externalRefs|Where-Object referenceType -eq 'purl'|ForEach-Object {$_.referenceLocator})
      $fixed=@($v.affected|Where-Object {$_.package.purl -cin $purls}|ForEach-Object {$_.ranges}|ForEach-Object {$_.events}|ForEach-Object {$_.fixed}|Where-Object {$_}|Select-Object -Unique)
      $recommendation=if($fixed.Count){'Reported fixed version(s): '+($fixed -join ', ')+'; verify applicable upgrade path.'}else{'Review advisory for remediation.'}
      if(!@($issues|Where-Object {$_.Reference -ceq $pkg.SPDXID -and $_.CVE -ceq $v.id}).Count){
       $issues+=[pscustomobject]@{Reference=[string]$pkg.SPDXID;CVE=[string]$v.id;Severity=$severity;Score=$scoreText;ScoreSource=$scoreSource;CWE='Unavailable';Recommendation=$recommendation;Description=[string]$v.summary;Source=[string]$ext.referenceLocator}
      }
     }catch{$parseFailures++}
    }
   }
  }
  $rows=@();foreach($o in $original){$matches=@($returned|Where-Object {$o.Reference -and $_.Reference -ceq $o.Reference});if(!$matches.Count -and $o.PURL -and @($original|Where-Object PURL -CEQ $o.PURL).Count -eq 1){$matches=@($returned|Where-Object {$_.PURL -ceq $o.PURL -and $_.Name -ceq $o.Name -and $_.Version -ceq $o.Version})};$r=$null;if($matches.Count -eq 1){$r=$matches[0]};$hits=@();if($r -and $r.Reference -and $r.Version -ceq $o.Version -and $r.Name -ceq $o.Name){$hits=@($issues|Where-Object Reference -ceq $r.Reference)};$missing=(!$o.Name -or !$o.Version -or $o.Version -in @('NONE','NOASSERTION','UNKNOWN'));$label=if($missing){'Insufficient name/version'}elseif($hits.Count){'Vulnerability reported'}elseif($matches.Count -ne 1){'Matching unverified - no unique API response entry'}else{'Matching unverified - no linked findings'};$rows+=[pscustomobject]@{Name=$o.Name;Version=$o.Version;VersionSpecificity=(Get-SbomVersionSpecificity $o.Version);VersionInterpretation=(Get-SbomVersionInterpretation $o.Version $o.PURL);PURL=$o.PURL;Returned=($matches.Count -eq 1);Findings=$hits.Count;Status=$label;InputLicense=$(if($o.License){$o.License}else{'Unavailable'});ReturnedLicense=$(if($r.License){$r.License}else{'Unavailable'})}}
  $script:sections['SBOM Components']=@($rows)
  $script:sections['SCA vulnerabilities']=$issues;$metrics=@([pscustomobject]@{Metric='Submitted inventory entries';Value=$original.Count},[pscustomobject]@{Metric='Returned inventory entries';Value=$returned.Count},[pscustomobject]@{Metric='Missing name or version';Value=@($rows|Where-Object Status -eq 'Insufficient name/version').Count},[pscustomobject]@{Metric='Potentially non-specific component versions';Value=@($rows|Where-Object VersionSpecificity -eq 'Potentially non-specific').Count},[pscustomobject]@{Metric='Component versions not flagged';Value=@($rows|Where-Object VersionSpecificity -eq 'Not flagged').Count},[pscustomobject]@{Metric='Missing PURL';Value=@($rows|Where-Object {!$_.PURL}).Count},[pscustomobject]@{Metric='Vulnerable Libraries';Value=$(if(!$issues.Count){'Unable to determine'}else{@($rows|Where-Object Status -eq 'Vulnerability reported').Count})},[pscustomobject]@{Metric='Versioned matching unverified';Value=@($rows|Where-Object Status -like 'Matching unverified*').Count},[pscustomobject]@{Metric='Returned vulnerability-component records';Value=$issues.Count})
  foreach($severity in @('Critical','High','Medium','Low')){$metrics+=[pscustomobject]@{Metric="$severity Risk Vulnerabilities";Value=$(if(!$issues.Count){'Unable to determine'}else{@($issues|Where-Object Severity -eq $severity).Count})}}
  $script:sections['SCA summary']=$metrics;$state='Completed - coverage unverified';$message='No persistent platform record observed. Returned inventory is not proof of matching. No findings is not proof of safety. Unable to determine means insufficient vulnerability evidence to establish a count. Severity scores may differ by format: SPDX uses returned numeric CVSS scores; CycloneDX uses Veracode ratings. Counts represent reported findings only. No vulnerable method analysis.'
  if($parseFailures){$state='Completed with warnings - coverage unverified';$message+=" $parseFailures SPDX advisory record(s) could not be parsed; findings may be incomplete."};if(@($issues|Where-Object {$_.Severity -in @('Unknown','None')}).Count){$message+=' Some findings have unknown or zero severity and are not included in Critical/High/Medium/Low counts.'}
 }catch{$message="Assessment not completed. Stage: $stage. HTTP: $http. No security conclusion. Check input, credentials, permissions, connectivity or service status as applicable. No automatic retry.";if($stage -eq 'Credential format / signature'){$message+=' Expected 32 hex ID and 128 hex secret.'}}
 finally{
  $id=$null;$secret=$null;$auth=$null;if($response){$response.Dispose()};if($request){$request.Dispose()}elseif($multipart){$multipart.Dispose()};if($client){$client.Dispose()}elseif($handler){$handler.Dispose()}
  $record=[pscustomobject]@{Time=(Get-Date -Format o);Method='SBOM SCA (REST API)';Status=$state;HTTP=$http;ExitCode=$(if($state -like 'Completed*'){0}else{1});ScanID='Not returned';ReportUrl='';ScopePolicy='Supplied inventory';ScopeNote='Coverage unverified';LogFolder=$dir;OriginalSHA256=$script:sbom.Hash;SavedResponseSHA256=$responseHash;Diagnostic=$message;ElapsedSeconds=[int]((Get-Date)-$started).TotalSeconds}
  if($state -eq 'Not completed'){foreach($key in @('SCA summary','SCA vulnerabilities','SBOM Components')){[void]$script:sections.Remove($key)}};$script:scanRecords=@($record);$script:sections['SBOM evidence']=@($record);$script:sections['SCA warnings']=@([pscustomobject]@{Warning=$message});$script:sections['Post-scan guidance']=@([pscustomobject]@{Status=$state;Guidance=$message})
  if($dir){try{$record|ConvertTo-Json -Depth 5|Set-Content -LiteralPath (Join-Path $dir 'assessment-summary.json') -Encoding UTF8}catch{$message+=' Evidence summary could not be saved.'}}
  $script:sections['SCA summary']=@($script:sections['SCA summary']|Where-Object {$_})+@([pscustomobject]@{Metric='Assessment limitations / warnings';Value=$message},[pscustomobject]@{Metric='Version interpretation';Value='Informational only; does not establish resolved versions or vulnerability coverage.'})
  foreach($key in @('SCA summary','SCA vulnerabilities','SCA warnings','SBOM Components')){Set-Grid $key @($script:sections[$key]|Where-Object {$_})}
  $resultBrief.Text="$state`r`n$message`r`nEvidence: $dir";$status.Text=$state;$resultBrief.Visible=$false;$resultTabs.Visible=$true;$resultTabs.BringToFront();$resultTabs.SelectedIndex=0;$scanOutput.Text=$resultBrief.Text;$resultStatus.Text=$state;$scanStatus.Text=$state;$script:warningText=$message;$views['Warnings'].Text=$message;$logButton.Enabled=[bool]$dir;$script:busyOperation=$false;$form.Enabled=$true;Update-ScanButtonState;$tabs.SelectedTab=$resultsPage
 }
}

function Import-AssessmentSbom {
 $d=New-Object Windows.Forms.OpenFileDialog;$d.Filter='JSON SBOM (*.json;*.sbom;*.cdx;*.spdx)|*.json;*.sbom;*.cdx;*.spdx|All files (*.*)|*.*';$d.CheckFileExists=$true
 try{if($d.ShowDialog() -ne 'OK'){return};$path=$d.FileName}finally{$d.Dispose()}
 try{
  $item=Get-Item -LiteralPath $path -ErrorAction Stop
  if($item.Length -gt 20971520 -or $item.Length -eq 0){throw 'SBOM must be nonempty and no larger than 20 MiB.'}
  if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Select a regular JSON file.'}
  $bytes=[IO.File]::ReadAllBytes($path);if($bytes.Length -gt 20971520){throw 'SBOM exceeds size limit.'}
  $utf=New-Object Text.UTF8Encoding($false,$true);try{$j=$utf.GetString($bytes).TrimStart([char]0xFEFF)|ConvertFrom-Json -ErrorAction Stop}catch{throw 'Invalid JSON or UTF-8 encoding. Select a valid CycloneDX or SPDX JSON SBOM.'}
  if($j.bomFormat -ceq 'CycloneDX' -and $j.specVersion -in @('1.2','1.3','1.4','1.5')){$format='CycloneDX';$version=$j.specVersion;$entries=@(Get-Components $j.components);$leaf='input-bom.json';$name=$j.metadata.component.name;$release=$j.metadata.component.version;$missing=@($entries|Where-Object {!$_.name -or !$_.version}).Count}
  elseif($j.spdxVersion -in @('SPDX-2.2','SPDX-2.3')){$format='SPDX';$version=$j.spdxVersion;$entries=@($j.packages|Where-Object {$_});$leaf='input-spdx.json';$name=$j.name;$release='Unable to determine';$missing=@($entries|Where-Object {!$_.name -or (!$_.versionInfo -or $_.versionInfo -in @('NOASSERTION','NONE'))}).Count}
  else{throw 'Unsupported SBOM. Select CycloneDX JSON 1.2-1.5 or SPDX JSON 2.2-2.3.'}
  if(!$entries.Count){throw 'No top-level components or packages found.'}
  
  $quality=Get-SbomQuality $j $format $version $name $release;$quality.Metrics=@([pscustomobject]@{Check='SBOM File Name';Result=$item.Name})+@($quality.Metrics)
  if($scanChoice.SelectedIndex -eq 3){
   $compat=Get-SbomAgentReadiness $j $format;$quality.Metrics=@($quality.Metrics)+@($compat.Metrics);$quality.Recommendations=@($quality.Recommendations)+@($compat.Recommendations)
   if($compat.Recommendations.Count){foreach($m in $quality.Metrics){if($m.Check -eq 'Quality classification' -and $m.Result -eq 'Basic quality checks passed'){$m.Result='Improved SBOM recommended - agent compatibility warning'}}}
  }
  if($script:ownedRoots.Count -or $script:result){
   $onlySbom=($script:sbom -and $script:ownedRoots.Count -eq 1 -and $script:ownedRoots[0] -eq (Split-Path -Parent $script:sbom.Copy))
   if(!(Invoke-AssessmentCleanup -AutomaticSbom:$onlySbom)){return}
  }
  $script:exported=$false;$script:sbom=$null;$script:result=$null;$script:scanRoot=$null;$startScan.Enabled=$false;$save.Enabled=$false
  $root=Join-Path ([IO.Path]::GetTempPath()) ('isa-'+[guid]::NewGuid().ToString('N').Substring(0,16));[void](New-Item -ItemType Directory -Path $root -ErrorAction Stop);$script:ownedRoots.Add($root);$cleanup.Enabled=$true
  $copy=Join-Path $root $leaf;[IO.File]::WriteAllBytes($copy,$bytes);$hash=(Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash
  $script:sbom=[pscustomobject]@{Copy=$copy;Hash=$hash;Format=$format;Version=$version;Document=$j};$script:scanRoot=$root;$script:assessmentInput=$path;$script:assessmentRevision='';$script:assessmentCommit='Not applicable - supplied SBOM; original source commit not established'
  Reset-ScanPresentation;Reset-Readiness;$script:scanRecords=@();$script:reportUrl='';$script:logFolder=$null;$resultBrief.Clear();$scanOutput.Clear();$resultStatus.Text='No scan results yet.'
  foreach($g in $grids.Values){$g.DataSource=$null};foreach($v in $views.Values){$v.Clear()}
  $script:result=[pscustomobject]@{IsSbom=$true;Rows=@();Commands=@();Count=$entries.Count}
  $script:sections=[ordered]@{'SBOM identity'=@([pscustomobject]@{File=$item.Name;Format=$format;SchemaVersion=$version;SHA256=$hash;DeclaredName=$name;DeclaredVersion=$release;InventoryEntries=$entries.Count;MissingNameOrVersion=$missing;Provenance='User supplied; not independently verified';Validation='JSON parse and basic format/version checks only'});'Assessment plan'=@(Get-Plan $script:result);'Readiness summary'=@([pscustomobject]@{OverallStatus='Not Applicable - SBOM SCA';QuickReadiness='Not applicable';Proceed='Verify provenance and authorized disclosure';Installation='No project runtime required';Limitations='Supplied inventory only; full schema and completeness not verified'})}
  $script:quality=$quality;$script:sections['SBOM quality assessment']=$quality.Metrics;$script:sections['SBOM quality recommendations']=@($quality.Recommendations|ForEach-Object {[pscustomobject]@{Recommendation=$_}});$qualityText.Text=(@($quality.Metrics|ForEach-Object {$_.Check+': '+$_.Result})+@('','RECOMMENDATIONS')+$quality.Recommendations) -join "`r`n"
  $missingPurl=@(Get-SbomRows $j $format | Where-Object {!$_.PURL}).Count;$script:sections['SBOM identity'][0] | Add-Member -NotePropertyName MissingPURL -NotePropertyValue $missingPurl;$script:summary="SBOM: $($item.Name)`r`nFormat: $format $version`r`nSHA-256: $hash`r`nInventory entries: $($entries.Count)`r`nMissing name or version: $missing`r`nMissing PURL: $missingPurl`r`nDeclared software: $name $release"
  $script:warningText='Supplied inventory only. Basic format checks are not full schema validation. Verify provenance, deployment scope, version and completeness. Original SBOM is preserved; cleanup removes only the working copy.'
  if($scanChoice.SelectedIndex -eq 3){$script:warningText+=' Agent-based assessment uses Quick Scan with diagnostics, scans only the isolated copy, and does not repair missing identifiers or dependency relationships.'}
  $views['Overview'].Text=$script:summary;$views['Warnings'].Text=$script:warningText;Set-Grid 'Assessment plan' $script:sections['Assessment plan'];$status.Text='SBOM imported. Review identity before scanning.';$scanStatus.Text='SBOM imported. Ready for SBOM SCA.';$sbomInfo.Text=$script:summary;Update-ScanButtonState;$save.Enabled=$true;$cleanup.Enabled=$true;$tabs.SelectedTab=$readyPage
 }catch{[void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'SBOM import failed')}
}

function Select-ScanWorkflowTab {
 if($scanChoice.SelectedIndex -ne 1){$tabs.SelectedTab=$scanPage}else{$tabs.SelectedTab=$readyPage}
}
function Test-CurrentDiscovery {
 if($scanChoice.SelectedIndex -in @(2,3)){return ($null -ne $script:sbom -and $script:scanRoot -and (Test-Path -LiteralPath $script:sbom.Copy -PathType Leaf))}
 if($script:sbom){return $false}
 return ($null -ne $script:result -and $script:scanRoot -and
  $source.Text.Trim() -ceq $script:assessmentInput -and $ref.Text.Trim() -ceq $script:assessmentRevision -and
  (Test-Path -LiteralPath $script:scanRoot -PathType Container))
}
function Update-ScanButtonState {
 $startScan.Enabled= [bool](!$script:busyOperation -and !$script:readinessRunning -and !$script:scanProcess -and (Test-CurrentDiscovery))
 $save.Enabled=$startScan.Enabled
}
function Update-ScanMethod([switch]$Assess){
 $isSbom=$scanChoice.SelectedIndex -in @(2,3)
 $isAgent=$scanChoice.SelectedIndex -eq 3
 if($scanChoice.SelectedIndex -eq 2){$agentVersionStatus.Text='Agent version validation: Not applicable to SBOM REST API.'}elseif(!$script:agentGateEvidence){$agentVersionStatus.Text='Detected version: Not checked. Automatically checked before each agent scan.'}
 $qualityPanel.Visible=$isSbom;$readyLayout.Visible=!$isSbom;if($isSbom){$qualityPanel.BringToFront()}
 $wanted=if($isAgent){@('SCA summary','SCA vulnerabilities','SCA outdated libraries','SCA collectors','SCA warnings','SBOM Components')}elseif($isSbom){@('SCA summary','SCA vulnerabilities','SBOM Components')}else{@('SCA summary','SCA vulnerabilities','SCA outdated libraries','SCA collectors','SCA warnings')}
 $resultTabs.TabPages.Clear();foreach($key in $wanted){[void]$resultTabs.TabPages.Add($resultPages[$key])}
 $resultBar.Visible=$isAgent;$resultBar.Height=if($isAgent){40}else{0};$openReport.Visible=$isAgent;if($isAgent -and !$resultBar.Controls.Contains($openReport)){$resultBar.Controls.Add($openReport)};$resultTabs.Visible=$isSbom;$resultBrief.Visible=!$isSbom;if($isSbom){$resultTabs.BringToFront()}else{$resultBrief.BringToFront()}
 $run.Text=if($isSbom){'Select SBOM file'}else{'Discover repository'}
 $cleanup.Text=if($isSbom){'Reset Assessment'}else{'Complete Assessment Cleanup'}
 $source.Enabled=!$isSbom;$ref.Enabled=!$isSbom
 $scopeCaption.Visible=!$isSbom;$scopeBox.Visible=!$isSbom;$sbomInfo.Visible=$isSbom
 $debugBox.Visible=!$isSbom;$debugBox.Enabled=!$isSbom
 $layout.RowStyles[1].Height=if($isSbom){76}else{26};$layout.RowStyles[2].Height=if($isSbom){76}else{32};$layout.RowStyles[4].Height=0;$scanStatus.Visible=$false;$resultStatus.Visible=(!$isSbom -or $isAgent);$spinLabel.Visible=$false;$scanOutput.WordWrap=$isSbom;$scanOutput.ScrollBars=if($isSbom){'Vertical'}else{'Both'}
 if($isSbom){$sbomInfo.Text=if($script:sbom){$script:summary}else{'No SBOM selected. Select a CycloneDX or SPDX JSON file.'};$sbomInfo.BringToFront()}
 $cleanup.Enabled=($script:ownedRoots.Count -gt 0 -or $null -ne $script:result)
 Update-ScanButtonState
 if($isSbom){$startScan.Text=if($isAgent){'Run SBOM SCA (Quick Scan)'}else{'Run SBOM SCA (REST API)'};$methodLabel.Text=if($isAgent){'SBOM Quick Scan: supplied JSON via the SCA agent; diagnostics on; no application build.'}else{'REST API: supplied JSON only; no Git, bootstrap or agent required.'};$readyPage.Text='SBOM Quality';$readyPage.Enabled=$true;$readyButton.Enabled=$false;$scopeBox.Enabled=$false;$tabs.SelectedTab=$readyPage;$tabs.Invalidate();return}
 $quick=$scanChoice.SelectedIndex -eq 0
 $startScan.Text=if($quick){'Run Repository SCA (Quick Scan)'}else{'Run Repository SCA (Full Scan)'};$methodLabel.Text=if($quick){'Repository Quick Scan: supported dependency files and artifacts; no application build; coverage may be limited.'}else{'Repository Full Scan: deeper analysis may run untrusted build instructions; approved isolated VM only.'}
 $readyButton.Enabled=(!$script:busyOperation -and !$quick -and $null -ne $script:result -and !$script:scanProcess -and !$script:readinessRunning)
 $readyPage.Text='Scan Readiness'
 $readyPage.Enabled=!$quick
 Select-ScanWorkflowTab
 $tabs.Invalidate()
 $readyHeader.Text=if($quick){'QUICK SCA | Additional software checks are not needed. Review package information.'}else{'SCAN READINESS | Review software that may be needed for Full SCA.'}
 $readyButton.Visible=!$quick;$readyGrid.Visible=!$quick;$actionText.Visible=$true
 $readySplit.Panel1Collapsed=$quick
 $scopeBox.Enabled=(!$quick -and $scopeBox.Items.Count -gt 1)
 if(!(Test-CurrentDiscovery)){$readyButton.Enabled=$false;$scopeBox.Enabled=$false;if($script:result){$status.Text='Repository source, revision or workspace changed. Discover repository again.'};return}
 foreach($key in @('Scan readiness','Readiness summary','Collection options')){[void]$script:sections.Remove($key)}
 if($quick){
  $script:progressState.Stage='Evaluating Quick SCA eligibility...';$options=@(Get-CollectionOptions $script:result);$script:sections['Collection options']=$options
  $eligible=@($options|Where-Object QuickSCA -eq 'Candidate - verify coverage').Count -gt 0
  $script:sections['Readiness summary']=@([pscustomobject]@{OverallStatus='Not Applicable - Quick SCA';VersionChecks=$false;QuickCandidate=$eligible;QuickReadiness=(Get-QuickAlternativeGuidance $options);Proceed='Review the identified dependency files and scan results.';Limitations='Quick SCA may assess fewer software components than Full SCA.'})
  $readyNote.Text='Runtime readiness skipped. Review dependency evidence before scanning.'
  $evidenceLines=@($options|ForEach-Object {"$($_.Collector): $($_.QuickSCA) | $($_.LockEvidence)"})
  $views['Overview'].Text=$script:summary+"`r`n`r`nQUICK SCA EVIDENCE (coverage unverified)`r`n"+($evidenceLines -join "`r`n")
  $actionText.Text=$evidenceLines -join "`r`n"
  if(!$evidenceLines.Count){$actionText.Text='No recognized collector evidence.';$views['Overview'].AppendText('No recognized collector evidence in discovery results.')}
  $status.Text=if($eligible){'Repository discovery completed. Ready for Quick SCA.'}else{'Quick SCA requirements not met.'}
  $scanStatus.Text=$status.Text
  $tabs.SelectedTab=$scanPage
 }else{$views['Overview'].Text=$script:summary;$tabs.SelectedTab=$readyPage;$status.Text='Repository discovery completed. Review Scan Readiness.';if($Assess){Invoke-ReadinessAssessment}}
}
function Reset-AssessmentSession {
 Write-AppDiagnostic 'UI' 'Assessment session reset'
 $script:quality=$null;$qualityText.Text='No SBOM file selected.'
 $script:result=$null;$script:sbom=$null;$script:scanRoot=$null;$script:sections=[ordered]@{};$script:scanRecords=@();$script:exported=$false
 $script:assessmentInput=$null;$script:assessmentRevision=$null;$script:assessmentCommit=$null;$script:summary='';$script:warningText='';$script:reportUrl='';$script:logFolder=$null
 Reset-ScanPresentation;Reset-Readiness
 $script:agentGateEvidence=$null;$script:versionGateHandled=$false;$agentVersionStatus.Text=if($scanChoice.SelectedIndex -eq 2){'Agent version validation: Not applicable to SBOM REST API.'}else{'Detected version: Not checked. Automatically checked before each agent scan.'}
 $source.ReadOnly=$false;$ref.ReadOnly=$false;$source.Clear();$ref.Clear();$scopeBox.Items.Clear();[void]$scopeBox.Items.Add('Automatic repository discovery');$scopeBox.SelectedIndex=0;$scopeBox.Enabled=$false
 foreach($g in $grids.Values){$g.DataSource=$null};foreach($v in $views.Values){$v.Clear()}
 $resultBrief.Clear();$scanOutput.Clear();$envOutput.Clear();$sbomInfo.Clear();$resultStatus.Text='No scan results yet.';$openReport.Enabled=$false;$save.Enabled=$false;$cleanup.Enabled=$false;$startScan.Enabled=$false;$cancelScan.Enabled=$false
 $status.Text=if($scanChoice.SelectedIndex -in @(2,3)){'Ready for new assessment. Please select an SBOM file.'}else{'Ready for new assessment. Enter repository URL.'}
 $scanStatus.Text=$status.Text;$spinLabel.Text='Ready'
}
$script:previousMethod=$scanChoice.SelectedIndex
$script:changingMethod=$false
$scanChoice.Add_SelectedIndexChanged({
 if($script:appClosing -or $script:changingMethod){return}
 Write-AppDiagnostic 'UI' ('Scan method index='+$scanChoice.SelectedIndex)
 $next=$scanChoice.SelectedIndex;$previous=$script:previousMethod
 if(($next -in @(2,3) -or $previous -in @(2,3)) -and $next -ne $previous){
  if(($script:ownedRoots.Count -or $script:result) -and !(Invoke-AssessmentCleanup)){
   $script:changingMethod=$true;try{$scanChoice.SelectedIndex=$previous}finally{$script:changingMethod=$false};Update-ScanMethod;return
  }
  Reset-AssessmentSession
 }
 $script:previousMethod=$next;Update-ScanMethod -Assess
})
$source.Add_TextChanged({Update-ScanButtonState})
$ref.Add_TextChanged({Update-ScanButtonState})


function Enable-AssessmentGridSorting($grid){
 $grid.ShowCellToolTips=$false
 $grid.Add_DataBindingComplete({param($sender,$e) foreach($c in $sender.Columns){$c.SortMode='Programmatic'}})
 $grid.Add_ColumnHeaderMouseClick({param($sender,$e)
  if($script:appClosing -or $sender.IsDisposed -or $e.ColumnIndex -lt 0 -or $e.ColumnIndex -ge $sender.Columns.Count -or !$sender.DataSource){return}
  Write-AppDiagnostic 'UI' 'Grid sort'
  $column=$sender.Columns[$e.ColumnIndex];$property=$column.DataPropertyName;if(!$property){return}
  $descending=($column.HeaderCell.SortGlyphDirection -eq [Windows.Forms.SortOrder]::Ascending)
  $items=@($sender.DataSource | ForEach-Object {$_})
  $ordered=@($items | Sort-Object -Property @{Expression={ $v=$_.PSObject.Properties[$property].Value; $n=0.0; $d=[datetimeoffset]::MinValue; if($property -match 'date|published|updated|checkedutc|timestamp' -and [datetimeoffset]::TryParse([string]$v,[ref]$d)){return $d.UtcDateTime.Ticks};if([double]::TryParse([string]$v,[ref]$n)){return $n};return [string]$v }} -Descending:$descending)
  $list=New-Object System.Collections.ArrayList;foreach($item in $ordered){[void]$list.Add($item)}
  $sender.DataSource=$null;$sender.DataSource=$list
  foreach($c in $sender.Columns){$c.HeaderCell.SortGlyphDirection='None';if($c.DataPropertyName -eq $property){$c.HeaderCell.SortGlyphDirection=if($descending){'Descending'}else{'Ascending'}}}
 })
}

# Typography and spacing.
$uiBodyFont=$form.Font
$uiTabFont=New-Object Drawing.Font('Segoe UI',11,[Drawing.FontStyle]::Bold)
$uiHeaderFont=New-Object Drawing.Font('Segoe UI',11,[Drawing.FontStyle]::Bold)
function Set-AssessmentUiStyle($control){
 if($control -is [Windows.Forms.TabControl]){
  $control.ShowToolTips=$false
  $control.Font=$uiTabFont
  $control.Padding=New-Object Drawing.Point(12,6)
 }else{$control.Font=$uiBodyFont}
 if($control -is [Windows.Forms.DataGridView]){
  if(!$control.Tag -or $control.Tag -ne 'SortingEnabled'){Enable-AssessmentGridSorting $control;$control.Tag='SortingEnabled'}
  $control.DefaultCellStyle.Font=$uiBodyFont
  $control.DefaultCellStyle.Padding=New-Object Windows.Forms.Padding(4,3,4,3)
  $control.ColumnHeadersDefaultCellStyle.Font=$uiHeaderFont
  $control.ColumnHeadersHeightSizeMode='AutoSize'
  if([object]::ReferenceEquals($control,$cveGrid) -or [object]::ReferenceEquals($control,$readyGrid)){$control.DefaultCellStyle.WrapMode='False';$control.AutoSizeRowsMode='None';$control.RowTemplate.Height=32;$control.SelectionMode='FullRowSelect';$control.MultiSelect=$false}else{$control.AutoSizeRowsMode='AllCells'}
 }
 if($control -is [Windows.Forms.Button] -or $control -is [Windows.Forms.CheckBox] -or $control -is [Windows.Forms.ComboBox] -or $control -is [Windows.Forms.TextBox] -or $control -is [Windows.Forms.Label]){
  $control.Margin=New-Object Windows.Forms.Padding(4,4,4,4)
 }
 if($control -is [Windows.Forms.Button]){$control.MinimumSize=New-Object Drawing.Size(0,32)}
 foreach($child in $control.Controls){Set-AssessmentUiStyle $child}
}
Set-AssessmentUiStyle $form
# Also style detached pages and nested tabs retained for data binding.
foreach($page in @($resultTabs,$readyDetails)){Set-AssessmentUiStyle $page}
$readyHeader.Font=$uiHeaderFont
$readyLayout.Add_SizeChanged({
 $width=[math]::Max(100,$readyLayout.ClientSize.Width-$readyLayout.Padding.Horizontal-12)
 $readyNote.MaximumSize=New-Object Drawing.Size($width,0)
 $readyHeader.MaximumSize=New-Object Drawing.Size($width,0)
})
$tabs.DrawMode='OwnerDrawFixed'
$tabs.Add_Selecting({param($sender,$e)
 if($e.TabPage -eq $readyPage -and $scanChoice.SelectedIndex -eq 0){$e.Cancel=$true}
})
$tabs.Add_DrawItem({param($sender,$e)
 if($script:appClosing -or $sender.IsDisposed -or $e.Index -lt 0 -or $e.Index -ge $sender.TabPages.Count){return}
 try{
 $disabled=($sender.TabPages[$e.Index] -eq $readyPage -and $scanChoice.SelectedIndex -eq 0)
 $selected=$e.Index -eq $sender.SelectedIndex
 $bg=if($selected){[Drawing.Color]::FromArgb(36,90,146)}else{[Drawing.Color]::FromArgb(233,237,242)}
 $fg=if($disabled){[Drawing.Color]::FromArgb(150,150,150)}elseif($selected){[Drawing.Color]::White}else{[Drawing.Color]::FromArgb(51,51,51)}
 $brush=New-Object Drawing.SolidBrush($bg)
 try{$e.Graphics.FillRectangle($brush,$e.Bounds);[Windows.Forms.TextRenderer]::DrawText($e.Graphics,$sender.TabPages[$e.Index].Text,$sender.Font,$e.Bounds,$fg,([Windows.Forms.TextFormatFlags]::HorizontalCenter -bor [Windows.Forms.TextFormatFlags]::VerticalCenter))}finally{$brush.Dispose()}
 }catch{Write-AppFault 'Main tab drawing' $_}
})
$tabs.Add_SelectedIndexChanged({if(!$script:appClosing -and !$tabs.IsDisposed){Write-AppDiagnostic 'UI' ('Main tab index='+$tabs.SelectedIndex);$tabs.Invalidate()}})
foreach($nested in @($resultTabs,$readyDetails)){
 $nested.DrawMode='OwnerDrawFixed'
 $nested.Add_DrawItem({param($sender,$e)
 if($script:appClosing -or $sender.IsDisposed -or $e.Index -lt 0 -or $e.Index -ge $sender.TabPages.Count){return}
  try{
  $selected=$e.Index -eq $sender.SelectedIndex
  $bg=if($selected){[Drawing.Color]::FromArgb(36,90,146)}else{[Drawing.Color]::FromArgb(233,237,242)}
  $fg=if($selected){[Drawing.Color]::White}else{[Drawing.Color]::FromArgb(51,51,51)}
  $brush=New-Object Drawing.SolidBrush($bg)
  try{$e.Graphics.FillRectangle($brush,$e.Bounds);[Windows.Forms.TextRenderer]::DrawText($e.Graphics,$sender.TabPages[$e.Index].Text,$sender.Font,$e.Bounds,$fg,([Windows.Forms.TextFormatFlags]::HorizontalCenter -bor [Windows.Forms.TextFormatFlags]::VerticalCenter))}finally{$brush.Dispose()}
  }catch{Write-AppFault 'Nested tab drawing' $_}
 })
 $nested.Add_SelectedIndexChanged({param($sender,$e) if(!$script:appClosing -and !$sender.IsDisposed){Write-AppDiagnostic 'UI' ('Nested tab index='+$sender.SelectedIndex);$sender.Invalidate()}})
}
Update-ScanMethod
$tabs.SelectedTab=$configPage
$tabs.Invalidate()
# Read-only published release check. Startup and hourly when idle, without blocking scans.
$script:agentReleasePowerShell=$null;$script:agentReleaseAsync=$null
$script:agentReleaseNextCheck=[DateTime]::UtcNow
$script:agentReleaseResult=$null;$script:agentReleaseCheckedAt=$null;$script:agentReleaseAlerted=@{}
function Set-AgentReleaseDisplay {
 $checked=if($script:agentReleaseCheckedAt){$script:agentReleaseCheckedAt.ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss')}else{'Not checked'}
 Refresh-AgentPolicyLabel
 if(!$script:agentReleaseResult){
  $agentReleaseLabel.Text='Latest published engine: Unable to verify'
  $agentReleaseStatusLabel.Text="Release check unavailable | Last attempted: $checked | Scans may continue under the local version policy."
  $agentReleaseStatusLabel.ForeColor=[Drawing.Color]::DarkOrange
  return
 }
 $r=$script:agentReleaseResult
 $date=if($r.ReleaseDate){$r.ReleaseDate}else{'Date unavailable'}
 $agentReleaseLabel.Text="Latest published engine: $($r.Version) | Release date: $date"
 $reference=''
 try{$reference=(Get-AgentVersionPolicy).Reference}catch{}
 $comparison=Get-AgentReleaseComparison $r.Version $reference
 $notice=if($r.UnversionedNoteDate){" | Newer agent-related note without a confirmed version: $($r.UnversionedNoteDate)"}else{''}
 $agentReleaseStatusLabel.Text="$comparison$notice | Checked: $checked"
 $agentReleaseStatusLabel.ForeColor=if($comparison -like 'No newer*' -and !$notice){[Drawing.Color]::DarkGreen}else{[Drawing.Color]::DarkOrange}
}
function Start-AgentReleaseCheck {
 if($script:appClosing -or $script:agentReleasePowerShell -or $script:busyOperation -or $script:scanProcess -or $script:readinessRunning){return}
 $script:agentReleaseNextCheck=[DateTime]::UtcNow.AddHours(1)
 $agentReleaseStatusLabel.Text='Checking official Veracode SCA release notes (no agent download)...'
 $agentReleaseStatusLabel.ForeColor=[Drawing.Color]::DimGray
 try{
  # Copy trusted local function bodies into the private runspace, never website text.
  $parser=(Get-Command Get-LatestPublishedAgentRelease -CommandType Function).ScriptBlock.ToString()
  $lookup=(Get-Command Invoke-AgentReleaseLookup -CommandType Function).ScriptBlock.ToString()
  $code='function Get-LatestPublishedAgentRelease {'+[Environment]::NewLine+$parser+[Environment]::NewLine+'}'+[Environment]::NewLine+$lookup
  $script:agentReleasePowerShell=[powershell]::Create()
  [void]$script:agentReleasePowerShell.AddScript($code)
  $script:agentReleaseAsync=$script:agentReleasePowerShell.BeginInvoke()
 }catch{
  if($script:agentReleasePowerShell){try{$script:agentReleasePowerShell.Dispose()}catch{}}
  $script:agentReleasePowerShell=$null;$script:agentReleaseAsync=$null;$script:agentReleaseResult=$null;$script:agentReleaseCheckedAt=[DateTime]::UtcNow
  Set-AgentReleaseDisplay
  Write-AppDiagnostic 'RELEASE_CHECK' 'Unable to start release check'
 }
}
function Complete-AgentReleaseCheck {
 if(!$script:agentReleasePowerShell -or !$script:agentReleaseAsync -or !$script:agentReleaseAsync.IsCompleted){return}
 $script:agentReleaseResult=$null
 $script:agentReleaseCheckedAt=[DateTime]::UtcNow
 try{
  $items=@($script:agentReleasePowerShell.EndInvoke($script:agentReleaseAsync))
  if($items.Count -ne 1 -or $script:agentReleasePowerShell.HadErrors){throw 'Unverified release response.'}
  if((Get-AgentReleaseComparison ([string]$items[0].Version) '3.8.128') -eq 'Unable to compare versions'){throw 'Invalid version.'}
  $script:agentReleaseResult=$items[0]
  Write-AppDiagnostic 'RELEASE_CHECK' ('Published engine='+$script:agentReleaseResult.Version)
 }catch{Write-AppDiagnostic 'RELEASE_CHECK' 'Unable to verify published engine'}
 finally{
  try{$script:agentReleasePowerShell.Dispose()}catch{}
  $script:agentReleasePowerShell=$null;$script:agentReleaseAsync=$null
 }
 Set-AgentReleaseDisplay
}
function Show-AgentReleaseAlert {
 # Never interrupt a scan, discovery, readiness check, or another modal conversation.
 if($script:appClosing -or $script:busyOperation -or $script:scanProcess -or $script:readinessRunning -or $script:agentReleasePowerShell -or !$script:agentReleaseResult -or [Windows.Forms.Form]::ActiveForm -ne $form){return}
 $reference=''
 try{$reference=(Get-AgentVersionPolicy).Reference}catch{return}
 $r=$script:agentReleaseResult
 $isNew=(Get-AgentReleaseComparison $r.Version $reference) -like 'New engine*'
 $hasUnversioned=[bool]$r.UnversionedNoteDate
 $key=if($isNew){'version:'+$r.Version}elseif($hasUnversioned){'note:'+$r.UnversionedNoteDate}else{''}
 if(!$key -or $script:agentReleaseAlerted.ContainsKey($key)){return}
 $script:agentReleaseAlerted[$key]=$true
 $message=if($isNew){'Veracode published SCA engine '+$r.Version+' (ISO reference '+$reference+'). Regression testing is recommended before approving the new version.'}else{'Veracode published a newer agent-related note dated '+$r.UnversionedNoteDate+' without an explicit engine version. Review the release notes to confirm whether an engine change occurred.'}
 if($isNew -and $hasUnversioned){$message+=' A newer agent-related note does not specify a version; review it as well.';$script:agentReleaseAlerted['note:'+$r.UnversionedNoteDate]=$true}
 $message+=[Environment]::NewLine+[Environment]::NewLine+'No agent or bootstrap was downloaded or executed by this check. The ISO version reference and scan policy are unchanged.'+[Environment]::NewLine+[Environment]::NewLine+'Official release notes: https://docs.veracode.com/updates/r/c_all_sca'
 $agentReleaseTimer.Stop()
 try{[void][Windows.Forms.MessageBox]::Show($form,$message,'Veracode SCA engine release notice',[Windows.Forms.MessageBoxButtons]::OK,[Windows.Forms.MessageBoxIcon]::Information)}
 finally{if(!$script:appClosing){$agentReleaseTimer.Start()}}
}
$agentReleaseTimer=New-Object Windows.Forms.Timer;$agentReleaseTimer.Interval=1000
$agentReleaseTimer.Add_Tick({
 if($script:appClosing){$agentReleaseTimer.Stop();return}
 try{
  if($script:agentReleasePowerShell){Complete-AgentReleaseCheck}
  if(!$script:agentReleasePowerShell -and [DateTime]::UtcNow -ge $script:agentReleaseNextCheck){Start-AgentReleaseCheck}
  Show-AgentReleaseAlert
 }catch{Write-AppDiagnostic 'RELEASE_CHECK' 'Release monitor error; scan policy unchanged';$script:agentReleaseResult=$null;$script:agentReleaseCheckedAt=[DateTime]::UtcNow;$script:agentReleaseNextCheck=[DateTime]::UtcNow.AddHours(1);try{Set-AgentReleaseDisplay}catch{}}
})
$form.Add_Shown({$agentReleaseTimer.Start();Start-AgentReleaseCheck})
# Independent low-frequency heartbeat. No external executable, network call or credential data.
$heartbeat=New-Object Windows.Forms.Timer;$heartbeat.Interval=60000
$heartbeat.Add_Tick({
 if($script:appClosing){return}
 try{
  $proc=[Diagnostics.Process]::GetCurrentProcess()
  try{Write-AppDiagnostic 'HEARTBEAT' ('workingSetMB='+[math]::Round($proc.WorkingSet64/1MB,1)+' | privateMB='+[math]::Round($proc.PrivateMemorySize64/1MB,1)+' | handles='+$proc.HandleCount+' | busy='+[bool]$script:busyOperation+' | scanActive='+[bool]$script:scanProcess+' | scanTimer='+$timer.Enabled+' | discoveryTimer='+$discoveryTimer.Enabled+' | spinnerTimer='+$spinnerTimer.Enabled)}finally{$proc.Dispose()}
 }catch{Write-AppFault 'Heartbeat' $_}
})
$form.Add_FormClosing({param($sender,$e) Write-AppDiagnostic 'CLOSING' ('reason='+$e.CloseReason+' | cancelled='+$e.Cancel)})
$form.Add_FormClosed({param($sender,$e) $script:appClosing=$true;Write-AppDiagnostic 'CLOSED' ([string]$e.CloseReason)})
try{
 Write-AppDiagnostic 'READY' 'Dialog starting'
 $heartbeat.Start()
 [void]$form.ShowDialog()
 Write-AppDiagnostic 'DIALOG_RETURN' 'Dialog returned'
}catch{
 Write-AppFault 'Main dialog' $_
 try{[void][Windows.Forms.MessageBox]::Show(('An unexpected application error occurred. Assessment results may be incomplete. Diagnostic log: '+$script:appDiagPath),'ISO application error')}catch{}
 throw
}finally{
 $script:appClosing=$true
 if($script:agentReleasePowerShell){try{$script:agentReleasePowerShell.Stop();$script:agentReleasePowerShell.Dispose()}catch{};$script:agentReleasePowerShell=$null;$script:agentReleaseAsync=$null}
 foreach($t in @($agentReleaseTimer,$heartbeat,$discoveryTimer,$spinnerTimer,$timer)){try{$t.Stop();$t.Dispose()}catch{Write-AppFault 'Timer disposal' $_}}
 foreach($c in @($tokenBox,$hmacId,$hmacSecret)){try{$c.Clear()}catch{Write-AppFault 'Credential control cleanup' $_}}
 try{$form.Dispose()}catch{Write-AppFault 'Form disposal' $_}
 foreach($font in @($uiBodyFont,$uiTabFont,$uiHeaderFont)){try{$font.Dispose()}catch{Write-AppFault 'Font disposal' $_}}
 Write-AppDiagnostic 'END' ('faultObserved='+$script:appFault)
}


