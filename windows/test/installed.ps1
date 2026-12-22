# Installs the app from its installer, the way a person would get it, opens a
# board made on the Mac by its file, and photographs the whole screen.

$ErrorActionPreference = 'Stop'
$shots = Join-Path $PSScriptRoot '..\test-results\shots'
New-Item -ItemType Directory -Force $shots | Out-Null
$installer = Join-Path $PSScriptRoot '..\release\Compartmentalize-Setup.exe'
$size = [math]::Round((Get-Item $installer).Length / 1MB, 1)
Write-Host "installer: $size MB"

Write-Host 'installing (silently, for this user only)'
Start-Process -FilePath $installer -ArgumentList '/S' -Wait

$exe = Get-ChildItem "$env:LOCALAPPDATA\Programs" -Recurse -Filter 'Compartmentalize.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $exe) { throw 'the app was not installed' }
Write-Host "installed: $($exe.FullName)"

$assoc = (Get-ItemProperty 'HKCU:\Software\Classes\.compartment' -ErrorAction SilentlyContinue).'(default)'
if (-not $assoc) { throw '.compartment files are not tied to the app' }
Write-Host ".compartment files open with: $assoc"

# The installer starts the app when it finishes; start from a clean slate
Get-Process Compartmentalize -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 2

$board = (Resolve-Path (Join-Path $PSScriptRoot '..\..\lib\test\fixtures\mac.compartment')).Path
Write-Host "opening $board"
Start-Process -FilePath $exe.FullName -ArgumentList "`"$board`""

$title = ''
for ($i = 0; $i -lt 30; $i++) {
	Start-Sleep -Seconds 1
	$title = (Get-Process Compartmentalize -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle } | Select-Object -First 1).MainWindowTitle
	if ($title -like 'mac*') { break }
	Write-Host "waiting for the window... ${i}s ($title)"
}
Write-Host "window title: $title"

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$bounds = [System.Windows.Forms.SystemInformation]::VirtualScreen
$bitmap = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
$graphics = [System.Drawing.Graphics]::FromImage($bitmap)
try {
	$graphics.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
	$bitmap.Save((Join-Path $shots 'installed-on-windows.png'))
	Write-Host "photographed the screen ($($bounds.Width)x$($bounds.Height))"
} catch {
	Write-Host "couldn't photograph the screen: $_"
}

Get-Process Compartmentalize -ErrorAction SilentlyContinue | Stop-Process -Force
if ($title -notlike 'mac*') { throw "the installed app didn't open the board (title: '$title')" }
Write-Host 'the installed app opened a Mac-made board'
