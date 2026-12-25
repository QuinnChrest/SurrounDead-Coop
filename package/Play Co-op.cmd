@echo off
rem Starts SurrounDead for co-op. Co-op uses its own copy of your saves, so your normal saves are never changed.
cd /d "%~dp0"
if not exist "SurrounDead.exe" (
  echo Put these files in your SurrounDead folder, next to SurrounDead.exe, then try again.
  pause
  exit /b 1
)
set "REAL=%LOCALAPPDATA%\SurrounDead\Saved"
set "COOP=%LOCALAPPDATA%\SurrounDead\Saved_SDCoopHost"
if not exist "%COOP%\SaveGames" if exist "%REAL%\SaveGames" (
  robocopy "%REAL%" "%COOP%" /E /XD Crashes Logs /NFL /NDL /NJH /NJS /NP
  if errorlevel 8 (
    echo Could not copy your saves, so the game was not started.
    pause
    exit /b 1
  )
)
start "" "%~dp0SurrounDead.exe" -nosteam -saveddirsuffix=SDCoopHost
exit /b 0
