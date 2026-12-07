param(
    [string]$GodotBin = $env:SHIFT_GODOT_BIN,
    [switch]$SkipSmoke,
    [switch]$ValidateOnly
)

$ErrorActionPreference = 'Stop'
$projectRoot = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
$buildRelativeDirectory = 'build\2.0'
$windowsRelativeDirectory = Join-Path $buildRelativeDirectory 'windows'
$zipRelativePath = Join-Path $buildRelativeDirectory 'zeitklus-2.0-windows-x64.zip'
$windowsDirectory = [System.IO.Path]::GetFullPath((Join-Path $projectRoot $windowsRelativeDirectory))
$zipPath = [System.IO.Path]::GetFullPath((Join-Path $projectRoot $zipRelativePath))
$markerPath = Join-Path ([System.IO.Path]::GetTempPath()) ('shift-startup-smoke-' + [guid]::NewGuid().ToString('N') + '.txt')
$releaseDll = Join-Path $projectRoot 'addons\webrtc_native\lib\libwebrtc_native.windows.template_release.x86_64.dll'
$requiredGodotTemplateVersion = '4.7.2.stable'
$requiredWindowsTemplateSha256 = 'D34D36F3BE1A6C49C56525AE86469B92E4F417DDF0B43CF00DD80C385C4B0562'

function Assert-ProjectChildPath([string]$Path, [string]$ExpectedRelativePath) {
    $expected = [System.IO.Path]::GetFullPath((Join-Path $projectRoot $ExpectedRelativePath))
    if (-not $Path.Equals($expected, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing filesystem operation outside the expected project path: $Path"
    }
    $rootPrefix = $projectRoot.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    if (-not $Path.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing filesystem operation outside project root: $Path"
    }
}

Assert-ProjectChildPath $windowsDirectory $windowsRelativeDirectory
Assert-ProjectChildPath $zipPath $zipRelativePath

if ([string]::IsNullOrWhiteSpace($GodotBin)) {
    $godotCommand = Get-Command godot -ErrorAction SilentlyContinue
    if ($null -ne $godotCommand) {
        $GodotBin = $godotCommand.Source
    }
}
if ([string]::IsNullOrWhiteSpace($GodotBin) -or -not (Test-Path -LiteralPath $GodotBin -PathType Leaf)) {
    throw 'Godot editor was not found. Set SHIFT_GODOT_BIN to the Godot 4.7.2 console executable or add godot to PATH.'
}
$GodotBin = (Resolve-Path -LiteralPath $GodotBin).Path
$godotFileName = [System.IO.Path]::GetFileName($GodotBin)
if ($godotFileName -match '_console\.exe$') {
    $editorCandidate = Join-Path ([System.IO.Path]::GetDirectoryName($GodotBin)) ($godotFileName -replace '_console(?=\.exe$)', '')
    if (Test-Path -LiteralPath $editorCandidate -PathType Leaf) {
        $GodotBin = (Resolve-Path -LiteralPath $editorCandidate).Path
    }
}
if (-not (Test-Path -LiteralPath $releaseDll -PathType Leaf)) {
    throw "Native WebRTC Windows x64 release library is missing: $releaseDll. Run scripts/install_webrtc.ps1."
}
if (-not (Test-Path -LiteralPath (Join-Path $projectRoot 'export_presets.cfg') -PathType Leaf)) {
    throw 'export_presets.cfg is missing.'
}

$versionOutput = ((Get-Item -LiteralPath $GodotBin).VersionInfo.ProductVersion -as [string]).Trim()
if ([string]::IsNullOrWhiteSpace($versionOutput)) {
    throw "Unable to read Godot version from $GodotBin."
}
$versionMatch = [regex]::Match($versionOutput, '^(?<version>\d+\.\d+(?:\.\d+)?)\.(?<status>[A-Za-z0-9_-]+)')
if (-not $versionMatch.Success) {
    throw "Unrecognized Godot version string: $versionOutput"
}
$templateVersion = $versionMatch.Groups['version'].Value + '.' + $versionMatch.Groups['status'].Value
if ($templateVersion -ne $requiredGodotTemplateVersion) {
    throw "This release is pinned to Godot $requiredGodotTemplateVersion; found $versionOutput."
}
$templateDirectory = Join-Path $env:APPDATA "Godot\export_templates\$templateVersion"
$releaseTemplate = Join-Path $templateDirectory 'windows_release_x86_64.exe'
if (-not (Test-Path -LiteralPath $releaseTemplate -PathType Leaf)) {
    throw "Godot $templateVersion Windows x64 export template is missing: $releaseTemplate. Install the matching export templates from Editor > Manage Export Templates."
}
$templateHash = (Get-FileHash -LiteralPath $releaseTemplate -Algorithm SHA256).Hash
if ($templateHash -ne $requiredWindowsTemplateSha256) {
    throw "Godot Windows export template hash mismatch. Expected $requiredWindowsTemplateSha256, found $templateHash."
}

if ($ValidateOnly) {
    Write-Output "validation_ok godot=$versionOutput template=$releaseTemplate webrtc=$releaseDll folder=$windowsDirectory zip=$zipPath"
    exit 0
}

function Publish-WindowsExport([string]$StagingDirectory, [string]$ExportDirectory, [string]$StagedZip) {
    $files = @(Get-ChildItem -LiteralPath $ExportDirectory -Recurse -File | ForEach-Object {
        $relativePath = $_.FullName.Substring($ExportDirectory.Length + 1)
        @{ Source = $_.FullName; Destination = Join-Path $windowsDirectory $relativePath }
    })
    # A ZIP becomes current only after every file in the loose build is current.
    $files += @{ Source = $StagedZip; Destination = $zipPath }
    $published = @()
    try {
        foreach ($file in $files) {
            $destination = $file.Destination
            if ([System.IO.File]::Exists($destination)) {
                if ((Get-FileHash -LiteralPath $file.Source).Hash -eq (Get-FileHash -LiteralPath $destination).Hash) {
                    continue
                }
                $file.Backup = Join-Path $StagingDirectory ("previous-$($published.Count).backup")
                [System.IO.File]::Replace($file.Source, $destination, $file.Backup)
            } else {
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destination) | Out-Null
                [System.IO.File]::Move($file.Source, $destination)
            }
            $published += $file
        }
    } catch {
        $publishError = $_
        $rollbackErrors = @()
        for ($index = $published.Count - 1; $index -ge 0; $index--) {
            $file = $published[$index]
            try {
                if ($file.ContainsKey('Backup')) {
                    [System.IO.File]::Replace($file.Backup, $file.Destination, ($file.Backup + '.rollback'))
                } else {
                    [System.IO.File]::Delete($file.Destination)
                }
            } catch {
                $rollbackErrors += "$($file.Destination) ($($_.Exception.Message))"
            }
        }
        if ($rollbackErrors.Count -gt 0) {
            throw "Could not update $destination. $($publishError.Exception.Message) Rollback also failed for $($rollbackErrors -join ', '). Backups are in $StagingDirectory."
        }
        throw "Could not update $destination. Close Zeitklus if it is using that file, then retry. $($publishError.Exception.Message)"
    }
}

function New-WindowsExport([string]$ExportDirectory, [string]$StagedZip) {
    $executablePath = Join-Path $ExportDirectory 'Zeitklus.exe'

    Write-Output "Exporting Zeitklus for Windows x64 with Godot $versionOutput..."
    $exportLogBase = Join-Path ([System.IO.Path]::GetTempPath()) ('shift-export-' + [guid]::NewGuid().ToString('N'))
    $exportOutputLog = $exportLogBase + '.out.log'
    $exportErrorLog = $exportLogBase + '.err.log'
    $quotedProjectRoot = '"' + $projectRoot + '"'
    $quotedExecutablePath = '"' + $executablePath + '"'
    $exportProcess = Start-Process -FilePath $GodotBin -ArgumentList @('--headless', '--path', $quotedProjectRoot, '--export-release', '"Windows x64"', $quotedExecutablePath) -RedirectStandardOutput $exportOutputLog -RedirectStandardError $exportErrorLog -PassThru -Wait -WindowStyle Hidden
    $exportOutput = if (Test-Path -LiteralPath $exportOutputLog) { Get-Content -LiteralPath $exportOutputLog -Raw } else { '' }
    $exportError = if (Test-Path -LiteralPath $exportErrorLog) { Get-Content -LiteralPath $exportErrorLog -Raw } else { '' }
    if (-not [string]::IsNullOrWhiteSpace($exportOutput)) { Write-Output $exportOutput.TrimEnd() }
    if (-not [string]::IsNullOrWhiteSpace($exportError)) { Write-Output $exportError.TrimEnd() }
    Remove-Item -LiteralPath $exportOutputLog,$exportErrorLog -Force -ErrorAction SilentlyContinue
    if ($exportProcess.ExitCode -ne 0) {
        throw "Godot export failed with exit code $($exportProcess.ExitCode)."
    }
    if (-not (Test-Path -LiteralPath $executablePath -PathType Leaf)) {
        throw "Export did not produce $executablePath."
    }

    $exportedWebRtc = Get-ChildItem -LiteralPath $ExportDirectory -Recurse -File |
        Where-Object { $_.Name -eq 'libwebrtc_native.windows.template_release.x86_64.dll' } |
        Select-Object -First 1
    if ($null -eq $exportedWebRtc) {
        throw 'Export is missing the native WebRTC Windows x64 release library.'
    }

    if (-not $SkipSmoke) {
        if (Test-Path -LiteralPath $markerPath) {
            Remove-Item -LiteralPath $markerPath -Force
        }
        $smokeArgument = '--startup-smoke="' + $markerPath + '"'
        $process = Start-Process -FilePath $executablePath -ArgumentList @('--headless', '--audio-driver', 'Dummy', '--', $smokeArgument) -PassThru -Wait -WindowStyle Hidden
        if ($process.ExitCode -ne 0) {
            throw "Exported game startup smoke test failed with exit code $($process.ExitCode)."
        }
        if (-not (Test-Path -LiteralPath $markerPath -PathType Leaf)) {
            throw 'Exported game did not write its startup smoke marker.'
        }
        $marker = Get-Content -LiteralPath $markerPath -Raw
        if ($marker -notmatch 'startup_ok' -or $marker -notmatch 'webrtc_ok') {
            throw "Startup marker did not confirm the app and WebRTC extension: $marker"
        }
        Remove-Item -LiteralPath $markerPath -Force
    }

    Compress-Archive -Path (Join-Path $ExportDirectory '*') -DestinationPath $StagedZip -CompressionLevel Optimal
    if (-not (Test-Path -LiteralPath $StagedZip -PathType Leaf)) {
        throw "ZIP creation failed: $StagedZip"
    }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::OpenRead($StagedZip)
    try {
        $entryNames = @($archive.Entries | ForEach-Object { $_.FullName.Replace('\', '/') })
        foreach ($requiredName in @('Zeitklus.exe', 'Zeitklus.pck')) {
            if ($entryNames -notcontains $requiredName) {
                throw "Windows ZIP is missing $requiredName."
            }
        }
        if (-not ($entryNames | Where-Object { $_ -like '*libwebrtc_native.windows.template_release.x86_64.dll' })) {
            throw 'Windows ZIP is missing the native WebRTC release DLL.'
        }
    } finally {
        $archive.Dispose()
    }
}

$buildDirectory = Split-Path -Parent $windowsDirectory
New-Item -ItemType Directory -Force -Path $buildDirectory | Out-Null
$lockPath = Join-Path $buildDirectory '.windows-export.lock'
$exportLock = [System.IO.FileStream]::new(
    $lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite,
    [System.IO.FileShare]::None, 1, [System.IO.FileOptions]::DeleteOnClose
)
$stagingName = '.windows-export-' + [guid]::NewGuid().ToString('N')
$stagingDirectory = Join-Path $buildDirectory $stagingName
Assert-ProjectChildPath $stagingDirectory (Join-Path $buildRelativeDirectory $stagingName)
$published = $false
try {
    $exportDirectory = Join-Path $stagingDirectory 'files'
    $stagedZip = Join-Path $stagingDirectory ([System.IO.Path]::GetFileName($zipPath))
    New-Item -ItemType Directory -Path $exportDirectory -Force | Out-Null
    New-Item -ItemType File -Path (Join-Path $stagingDirectory '.gdignore') | Out-Null
    New-WindowsExport $exportDirectory $stagedZip
    Publish-WindowsExport $stagingDirectory $exportDirectory $stagedZip
    $published = $true
} finally {
    $exportLock.Dispose()
    if (Test-Path -LiteralPath $stagingDirectory) {
        if ($published -or -not (Get-ChildItem -LiteralPath $stagingDirectory -Filter '*.backup' -File)) {
            Remove-Item -LiteralPath $stagingDirectory -Recurse -Force
        }
    }
}

Write-Output "export_ok folder=$windowsDirectory zip=$zipPath"
