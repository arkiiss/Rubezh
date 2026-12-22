@echo off
setlocal
pushd "%~dp0" || exit /b 1
if not defined SWIPL set "SWIPL=%CD%\runtime\swipl\bin\swipl.exe"
"%SWIPL%" -q -s prolog/client.pl -- %*
set "RESULT=%ERRORLEVEL%"
if not "%RESULT%"=="0" pause
popd
exit /b %RESULT%
