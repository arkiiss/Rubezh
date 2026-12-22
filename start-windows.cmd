@echo off
setlocal
pushd "%~dp0" || exit /b 1
if not defined JAVA_COMMAND set "JAVA_COMMAND=%CD%\runtime\java\bin\java.exe"
if not defined SWIPL set "SWIPL=%CD%\runtime\swipl\bin\swipl.exe"
if not exist "%JAVA_COMMAND%" (
    where "%JAVA_COMMAND%" >nul 2>nul || goto missing
)
if not exist "%SWIPL%" (
    where "%SWIPL%" >nul 2>nul || goto missing
)
"%JAVA_COMMAND%" -cp "lib/*" rubezh.Server
set "RESULT=%ERRORLEVEL%"
if not "%RESULT%"=="0" pause
popd
exit /b %RESULT%

:missing
echo A runtime was not found. Extract the complete archive to a folder first.
pause
popd
exit /b 1
