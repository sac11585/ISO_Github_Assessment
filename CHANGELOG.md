# Changelog

All notable changes to ISO Third-Party Software Assessment will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [2.38.9] - 2026-12-11

### Initial public release

First public stable release of ISO Third-Party Software Assessment, a Windows PowerShell 5.1 graphical utility supporting third-party software security assessments using Veracode Software Composition Analysis (SCA).

### Added

#### Software composition analysis

- Quick SCA: lightweight repository dependency assessment using supported manifests and lockfiles; selected by default.
- Full SCA: agent-based dependency assessment using applicable runtimes, package managers and dependency resolution.
- SBOM SCA: assessment of supplied CycloneDX or SPDX JSON inventories through the Veracode SBOM REST API, without requiring Git, the agent or its bootstrap for this assessment method.
- GitHub repository discovery with optional branch, tag or commit selection.
- Full SCA readiness assessment with runtime and package manager requirements, version checks and installation guidance.
- Dependency collection scope selection where supported, including alternative requirements files.
- SBOM quality assessment covering component names, versions, potentially non-specific versions, package URLs, license metadata and dependency relationships.

#### Results and evidence

- Structured SCA summaries, vulnerability findings, available remediation guidance, license information and assessment warnings.
- SBOM component inventory and returned vulnerability evidence, with explicit indicators for unverified matching and insufficient information.
- CVE reference navigation and detailed result review.
- HTML assessment report export, including assessment scope, available findings and limitations.
- Local scan logs and SBOM API response evidence for troubleshooting and review.
- Assessment cleanup and reset functions that preserve original SBOM files, exported reports and diagnostic evidence.

#### Configuration and security safeguards

- Veracode agent token configuration and separate HMAC API credentials for SBOM SCA.
- Optional local configuration persistence with explicit plaintext credential storage warnings.
- Full SCA authorization confirmation and guidance to use an approved isolated assessment environment.
- Bootstrap integrity reporting and explicit warnings when verification or dependency coverage cannot be established.
- Session-approved local tool version checks for Full SCA readiness.

#### Application diagnostics and stability

- Local per-session application diagnostic logs with startup, lifecycle, exception and shutdown information.
- Automatic 60-second heartbeat monitoring of working set memory, private memory, process handles and assessment activity.
- Best-effort startup log retention: 30 days and a 50 MB storage target, with logs associated with active processes preserved.
- Diagnostic log and folder access from the About & Assessment Scope tab.
- Disabled Windows Forms grid and tab tooltips to reduce exposure to observed native tooltip-related stability failures.
- Improved SBOM component display and assessment cleanup handling.

### Known limitations

- Quick SCA may provide incomplete dependency coverage. Full SCA may execute repository-controlled build or dependency installation logic and must be performed in an appropriately isolated, authorized environment.
- SBOM assessment quality depends on the submitted inventory. Returned components do not establish successful vulnerability matching or complete dependency coverage.
- SBOM SCA license information is metadata only; it does not constitute a license risk determination. Severity scores may differ between CycloneDX and SPDX responses.
- A completed assessment or absence of reported findings does not establish that software is secure, malware-free or approved for use.
- Optional saved credentials are stored in plaintext. Protect configuration files and do not publish or share credentials, sensitive reports or scan evidence.
- Extended stability testing does not guarantee that all application failures or resource leaks have been eliminated.

### Release asset

`ISO-Software-Assessment-v2.38.9.ps1`

Earlier versions were internal development releases and are not included in this public changelog.
