$ExpectedHash = "10BC386E11E0C1F25FAA9B34793DAF5202EF270B7D1A4C06FE71A274E65F6DCD"

$ActualHash = (Get-FileHash `
    -LiteralPath ".\ci_latest.ps1" `
    -Algorithm SHA256).Hash

Write-Host "Expected SHA-256: $ExpectedHash"
Write-Host "Actual SHA-256:   $ActualHash"

if ($ActualHash -eq $ExpectedHash) {
    Write-Host "HASH MATCH" -ForegroundColor Green
} else {
    Write-Host "HASH MISMATCH" -ForegroundColor Red
}