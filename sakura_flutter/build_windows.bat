@echo off
chcp 65001 >nul
setlocal

for %%I in ("%~dp0..") do set "PARENT_DIR=%%~fI"
for %%I in ("%~dp0.") do set "PROJECT_NAME=%%~nxI"

set "DRIVE="
for %%D in (W V U T S R Q P O N M) do (
  if not exist "%%D:\" (
    set "DRIVE=%%D:"
    goto :found
  )
)

echo No free drive letter available for ASCII path mapping.
exit /b 1

:found
echo Mapping "%PARENT_DIR%" to %DRIVE% to avoid MSBuild non-ASCII path issues...
subst %DRIVE% "%PARENT_DIR%"
if errorlevel 1 exit /b 1

set "PUB_HOSTED_URL="
set "FLUTTER_STORAGE_BASE_URL="

pushd "%DRIVE%\%PROJECT_NAME%"
flutter build windows --release
set "BUILD_EXIT=%ERRORLEVEL%"
popd

subst %DRIVE% /D
exit /b %BUILD_EXIT%
