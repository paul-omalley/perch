@echo off
rem Copies Perch's logs and reports into the Perch Windows Port folder on Google Drive so Claude can read them.
set "DEST=G:\My Drive\Apps\Perch\Windows Port\Perch for Windows\reports"
if not exist "%DEST%" mkdir "%DEST%"
xcopy /Y /I "%APPDATA%\Perch\logs\*" "%DEST%\" >nul
copy /Y "%APPDATA%\Perch\config.json" "%DEST%\config-now.json" >nul
echo Copied to %DEST%
pause
