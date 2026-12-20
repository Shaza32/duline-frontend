[CmdletBinding()]
param(
    [string] $StandardManifest,
    [string] $E2eManifest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$main = Join-Path $PSScriptRoot '../android/app/src/main'
$domains = @('root', 'file', 'database', 'sharedpref', 'external',
    'device_root', 'device_file', 'device_database', 'device_sharedpref')

function Assert-BackupManifest {
    param([string] $Path, [string] $ExpectedPackage)

    [xml] $manifest = Get-Content -LiteralPath $Path -Raw
    $application = $manifest.SelectSingleNode('/manifest/application')
    $namespace = 'http://schemas.android.com/apk/res/android'
    if ($null -eq $application -or
        $application.GetAttribute('allowBackup', $namespace) -cne 'false' -or
        $application.GetAttribute('fullBackupContent', $namespace) -cne '@xml/duline_backup_rules' -or
        $application.GetAttribute('dataExtractionRules', $namespace) -cne '@xml/duline_data_extraction_rules') {
        throw "Backup protection is missing or overridden in $Path."
    }
    if ($ExpectedPackage -and $manifest.DocumentElement.GetAttribute('package') -cne $ExpectedPackage) {
        throw "Unexpected package in $Path."
    }
}

function Assert-DomainExclusions {
    param([System.Xml.XmlElement] $Section)

    $rules = @($Section.SelectNodes('*'))
    if ($rules.Count -ne $domains.Count) {
        throw "Unexpected rule count under $($Section.Name)."
    }
    foreach ($domain in $domains) {
        if ($Section.SelectNodes("exclude[@domain='$domain' and @path='.']").Count -ne 1) {
            throw "$($Section.Name) must exclude the entire $domain domain."
        }
    }
}

Assert-BackupManifest (Join-Path $main 'AndroidManifest.xml')
[xml] $legacy = Get-Content -LiteralPath (Join-Path $main 'res/xml/duline_backup_rules.xml') -Raw
[xml] $modern = Get-Content -LiteralPath (Join-Path $main 'res/xml/duline_data_extraction_rules.xml') -Raw

Assert-DomainExclusions ($legacy.SelectSingleNode('/full-backup-content'))
if ($modern.SelectNodes('/data-extraction-rules/*').Count -ne 2) {
    throw 'Expected exactly the cloud-backup and device-transfer sections.'
}
foreach ($section in 'cloud-backup', 'device-transfer') {
    Assert-DomainExclusions ($modern.SelectSingleNode("/data-extraction-rules/$section"))
}

if ($StandardManifest) {
    Assert-BackupManifest $StandardManifest 'at.nestly.app'
}
if ($E2eManifest) {
    Assert-BackupManifest $E2eManifest 'at.nestly.app.e2e'
}
Write-Output 'PASS: Android backup policy'
