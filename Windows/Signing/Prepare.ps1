# Run on a clean Windows runner. Never send upstream binaries to the signing provider.
param(
    [Parameter(Mandatory)] [string] $Archive,
    [Parameter(Mandatory)] [string] $Work,
    [string] $Signed
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$owned = @('PaneFold.exe', 'PaneFold.dll', 'PaneFold.Core.dll')
[xml]$props = Get-Content -Raw -LiteralPath "$PSScriptRoot/../Directory.Build.props"
$version = $props.Project.PropertyGroup.Version
if ($version -cnotmatch '^\d+\.\d+\.\d+(-preview\.\d+)?$') { throw "Invalid Windows version $version" }
[xml]$policy = Get-Content -Raw -LiteralPath "$PSScriptRoot/SignPath.xml"
$rules = $policy.'artifact-configuration'.'zip-file'.'pe-file-set'
if ($rules.'product-name' -cne 'PaneFold' -or $rules.'product-version' -cne '${version}' -or
    (Compare-Object $owned @($rules.include.path) -CaseSensitive)) {
    throw 'SignPath policy and release allowlist disagree'
}

$stage = Join-Path $Work 'stage'
$root = Join-Path $stage 'PaneFold'
$inputDir = Join-Path $Work 'to-sign'
if (Test-Path -LiteralPath $Work) { throw 'A fresh working directory is required' }
New-Item -ItemType Directory -Path $inputDir | Out-Null
[IO.Compression.ZipFile]::ExtractToDirectory((Resolve-Path -LiteralPath $Archive).Path, $stage)
if ($Signed) {
    $returned = @(Get-ChildItem -LiteralPath $Signed -Force)
    if (Compare-Object $owned $returned.Name -CaseSensitive) { throw 'Unexpected signing response' }
}
foreach ($name in $owned) {
    $target = Join-Path $root $name
    $file = if ($Signed) { Join-Path $Signed $name } else { $target }
    $info = (Get-Item -LiteralPath $file).VersionInfo
    if ($info.ProductName -cne 'PaneFold' -or $info.ProductVersion -cne $version) {
        throw "Wrong identity or version for $name"
    }
    $signature = Get-AuthenticodeSignature -LiteralPath $file
    if (!$Signed) {
        if ($signature.Status -ne 'NotSigned') { throw "Unexpected signature for $name" }
        Copy-Item -LiteralPath $file -Destination $inputDir
        continue
    }
    if ($signature.Status -ne 'Valid' -or $signature.SignatureType -ne 'Authenticode' -or
        !$signature.TimeStamperCertificate -or
        $signature.SignerCertificate.GetNameInfo('SimpleName', $false) -cne 'SignPath Foundation') {
        throw "Missing or untrusted timestamped SignPath Foundation signature on $name"
    }
    Copy-Item -LiteralPath $file -Destination $target -Force
}
Write-Host "Verified the PaneFold $version file set."
if ($env:GITHUB_OUTPUT) { "version=$version" >> $env:GITHUB_OUTPUT }
if (!$Signed) { return }

# Keep the upstream runtimes intact. Only the documented OCR components can
# be unsigned. Never silently allow a new unsigned runtime or a bad signature.
$ocr = @('ocr/tesseract.exe', 'ocr/tesseract55.dll', 'ocr/leptonica-1.87.0.dll')
foreach ($file in Get-ChildItem -LiteralPath $root -File -Recurse) {
    if ($file.Extension -notin '.dll', '.exe') { continue }
    $relative = [IO.Path]::GetRelativePath($root, $file.FullName).Replace('\','/')
    if ($relative -cin $owned) { continue }
    $status = (Get-AuthenticodeSignature -LiteralPath $file.FullName).Status
    if ($status -eq 'Valid') { continue }
    if ($status -eq 'NotSigned' -and $relative -cin $ocr) {
        Write-Warning "Unsigned upstream OCR component: $relative"
        continue
    }
    throw "Unexpected signature status for $relative ($status)"
}
$test = Start-Process -FilePath "$root/PaneFold.exe" -ArgumentList '--self-test' -PassThru -Wait
if ($test.ExitCode -ne 0) { throw "Signed self-test failed ($($test.ExitCode))" }
$zip = Join-Path $Work 'PaneFold-win-x64.zip'
[IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip)
