@echo off
rem Starts the host copy without Steam networking, on a COPY of the saves (Saved_SDCoopHost).
rem The real saves in "Saved" are only read, and only the first time.
set "REAL=%LOCALAPPDATA%\SurrounDead\Saved"
set "TEST=%LOCALAPPDATA%\SurrounDead\Saved_SDCoopHost"
if not exist "%TEST%\SaveGames" (
  robocopy "%REAL%" "%TEST%" /E /NFL /NDL /NJH /NJS /NP
  if errorlevel 8 goto failed
)
if not exist "%TEST%\SaveGames" goto failed
start "" "C:\Modding\SurrounDead\game\SurrounDead.exe" -nosteam -saveddirsuffix=SDCoopHost
exit /b 0
:failed
echo Could not copy the saves, so the game was not started.
pause
exit /b 1
