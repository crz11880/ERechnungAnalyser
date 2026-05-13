[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Scope CurrentUser -Force -ErrorAction SilentlyContinue | Out-Null
Set-PSRepository -Name 'PSGallery' -InstallationPolicy Trusted
if (-not (Get-Module -ListAvailable -Name ps2exe)) {
    Install-Module -Name ps2exe -Scope CurrentUser -Force -AllowClobber
}
Import-Module ps2exe
$projectRoot = 'C:\Users\Christian\GitHub\ERAnalyse'
$projectExe = Join-Path $projectRoot 'xml_artikel_auswertung.exe'
Invoke-PS2EXE `
    -InputFile  (Join-Path $projectRoot 'xml_artikel_auswertung.ps1') `
    -OutputFile $projectExe `
    -NoConsole:$false `
    -Title      'ERAnalyse'
