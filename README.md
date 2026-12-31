# ISO_Github_Assessment
The  utility is designed to assist Information Security Office (ISO) personnel in evaluating third-party open-source and closed-source software using Veracode Software Composition Analysis (SCA). The utility provides a consistent assessment workflow for identifying software dependencies, known vulnerabilities, licensing considerations, runtime requirements, SBOM quality and dependency collection limitations. It supports departmental third-party risk management (TPRM) and software security assessments.

<h2>Key features</h2>
<li>GitHub Repository Discovery – Repository discovery using HTTPS, with optional branch, tag or commit selection.</li>
<li>Scan Readiness – Repository-specific runtime, package manager and installed software version recommendations.</li>
<li>Repository SCA (Quick Scan) – Default repository assessment method with reduced analysis depth.</li>
<li>Repository SCA (Full Scan) – Deeper repository analysis that may require dependency installation and execution of build instructions.</li>
<li>SBOM SCA (REST API) – Vulnerability assessment of existing SBOM files using the Veracode REST API.</li>
<li>SBOM SCA (Quick Scan) – Vulnerability and license risk assessment of supplied SBOM files using the Veracode SCA agent, without cloning the source repository or building the third-party software.</li>
<li>SBOM Format Support – Supports CycloneDX (versions 1.2 through 1.5) and SPDX (versions 2.2 and 2.3) JSON files for submission. Actual scan coverage depends on SBOM quality and Veracode compatibility.</li>
<li>SBOM Quality Assessment – Evaluates component names, versions, package URLs, license metadata, dependency relationships and available provenance information. Provides actionable recommendations, including ecosystem-specific SBOM generation tools and the ability to copy recommendations for sharing with software providers.</li>
<li>Assessment Results and Evidence Review – Provides vulnerability findings, licensing information where supported, outdated libraries, dependency collection evidence, scan warnings and assessment limitations.</li>
<li>Configuration Management – Allows saving and restoring Veracode configuration, including SCA agent tokens and HMAC API credentials. Saved credentials are stored in plaintext and must be appropriately protected.</li>
<li>Reporting and Diagnostics – Supports diagnostic logging and HTML assessment report export for documentation and incorporation into the departmental TPRM process.</li>

<h2>System requirements</h2>
<li>Windows environment supporting Windows PowerShell 5.1 and Windows Forms</li>
<li>Git for Windows - Git for Windows is available at https://git-scm.com/download/win.</li>
<li>Veracode PowerShell bootstrap - SHA256:10BC386E11E0C1F25FAA9B34793DAF5202EF270B7D1A4C06FE71A274E65F6DCD</li>
<li>Veracode SCA API token</li>
<li>Veracode HMAC API Credential</li>

<h2>Additional runtimes and package managers</h2>
Full SCA may require repository-specific software. Examples include Python/pip, Node.js/npm, Yarn, pnpm, Java JDK/Maven/Gradle, .NET SDK, Go, Rust/Cargo, PHP/Composer and Ruby/Bundler. The Scan Readiness tab identifies relevant tools and available version guidance.
Do not install every listed tool automatically. Install only approved, compatible software necessary to satisfy prerequisites or address demonstrated dependency collection gaps. <br/><br/>Quick SCA generally does not require native build toolchains for supported dependency evidence.

<h2>Veracode bootstrap integrity verification</h2>
Do not execute a bootstrap until its SHA-256 hash has been validated against an independently obtained - </br>
In Windows PowerShell, replace the example path with the actual bootstrap path inside the Check_BootStrap_Version.ps1 and execute the script. <br/>
<h2>Getting started</h2>
1. Obtain the approved utility, Git for Windows, SCA API token, and HMAC API Credential.</br>
2. Verify the integrity of the bootstrap before execution.</br>
3. Launch the utility from Windows Command Prompt:</br>
   <pre>     powershell.exe -NoProfile -Command "Unblock-File -LiteralPath '.\ISO-Software-Assessment-v2.40.2.ps1'" <br/>
     powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File ".\ISO-Software-Assessment-v2.40.2.ps1"</pre>
