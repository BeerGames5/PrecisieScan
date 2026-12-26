@echo off
setlocal
set "RS=C:\Program Files\Epic Games\RealityScan\RealityScan.exe"
if not exist "%RS%" for /d %%D in ("C:\Program Files\Epic Games\RealityScan*") do if exist "%%D\RealityScan.exe" set "RS=%%D\RealityScan.exe"
if not exist "%RS%" (
  echo RealityScan is niet gevonden. Installeer het via de Epic Games Launcher.
  pause
  exit /b 1
)
if "%~1"=="" (
  echo Sleep de map van je precisiescan op dit bestand.
  pause
  exit /b 1
)
set "SCAN=%~f1"
if not exist "%SCAN%\images\" (
  echo In deze map zit geen map images.
  pause
  exit /b 1
)
if not exist "%SCAN%\resultaat" mkdir "%SCAN%\resultaat"
"%RS%" -addFolder "%SCAN%\images" -align -selectMaximalComponent -setReconstructionRegionAuto -calculateHighModel -calculateTexture -save "%SCAN%\resultaat\project.rsproj" -exportSelectedModel "%SCAN%\resultaat\model.obj"
