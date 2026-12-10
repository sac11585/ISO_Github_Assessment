# ISO_Github_Assessment
The ISO Github Assessment utility is designed to assist Information Security Office (ISO) personnel in evaluating third-party software hosted in GitHub repositories using Veracode Agent-Based Software Composition Analysis (SCA). The utility provides a consistent assessment workflow for identifying software dependencies, known vulnerabilities, licensing considerations, runtime requirements and dependency collection limitations. It supports third-party risk management and software security assessments.

<h2>Key features</h2>
<li>GitHub repository discovery using HTTPS, with optional branch, tag or commit selection.</li>
<li>Repository-specific runtime and package manager recommendations.</li>
<li>Quick SCA and Full SCA using an authorized Veracode PowerShell bootstrap.</li>
<li>Installed software version-check authorization and mandatory Full SCA user acknowledgment.</li>
<li>Vulnerability, licensing and dependency collection evidence review.</li>
<li>Save and restore Veracode configuration.</li>
<li>Diagnostic logs and HTML assessment report export.</li>

<h2>System requirements</h2>
<li>Windows environment supporting Windows PowerShell 5.1 and Windows Forms</li>
<li>Git for Windows - Git for Windows is available at https://git-scm.com/download/win.</li>
<li>Veracode PowerShell bootstrap</li>
<li>Veracode SCA API token</li>

<h2>Additional runtimes and package managers</h2>
Full SCA may require repository-specific software. Examples include Python/pip, Node.js/npm, Yarn, pnpm, Java JDK/Maven/Gradle, .NET SDK, Go, Rust/Cargo, PHP/Composer and Ruby/Bundler. The Scan Readiness tab identifies relevant tools and available version guidance.
Do not install every listed tool automatically. Install only approved, compatible software necessary to satisfy prerequisites or address demonstrated dependency collection gaps. Quick SCA generally does not require native build toolchains for supported dependency evidence.

<h2>Veracode bootstrap integrity verification</h2>
Do not execute a bootstrap until its SHA-256 hash has been validated against an independently obtained - </br><b></b>10BC386E11E0C1F25FAA9B34793DAF5202EF270B7D1A4C06FE71A274E65F6DCD</b></br></br>
In Windows PowerShell, replace the example path with the actual bootstrap path: <br/>
<pre>
$bootstrap = 'C:\ApprovedTools\Veracode\ci.ps1'<br/>
$expected = '10BC386E11E0C1F25FAA9B34793DAF5202EF270B7D1A4C06FE71A274E65F6DCD'<br/>
if ($actual -ne $expected) {
    throw 'Bootstrap SHA-256 mismatch. Do not use this file.'
}
Write-Host 'Bootstrap SHA-256 matches the supplied reference.'
</pre>
<h2>Getting started</h2>
1. Obtain the approved utility, Git for Windows, and SCA API token.</br>
2. Verify the integrity and provenance of the utility and bootstrap before execution.</br>
3.Launch the utility from Windows Command Prompt:</br>
   <pre>     powershell.exe -NoProfile -Command "Unblock-File -LiteralPath '.\ISO-Software-Assessment-v2.35.8.ps1'" <br/>
     powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File ".\ISO-Software-Assessment-v2.35.8.ps1"</pre>
