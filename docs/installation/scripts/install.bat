@echo off
setlocal
set "SCRIPT_DIR=%~dp0"

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%install.ps1" %*
set "EXIT_CODE=%ERRORLEVEL%"

if %EXIT_CODE% neq 0 (
    echo.
    echo [ERROR] Ghost installation failed with exit code %EXIT_CODE%.
    pause
    exit /b %EXIT_CODE%
)

if "%~1"=="" (
    if exist "%SCRIPT_DIR%ghost.exe" (
        echo.
        set /p "START_NOW=Start Ghost now? [Y/N]: "
        if /I "%START_NOW%"=="Y" start "" "%SCRIPT_DIR%ghost.exe"
        if /I "%START_NOW%"=="J" start "" "%SCRIPT_DIR%ghost.exe"
    ) else (
        echo.
        pause
    )
)

endlocal
