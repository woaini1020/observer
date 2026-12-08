@echo off
chcp 65001 >nul
title STEP 2 - build tipa in cloud
cd /d "%~dp0"
echo ============================================
echo  STEP 2 : create repo, push, build on macOS
echo ============================================
echo.
"C:\Program Files\GitHub CLI\gh.exe" repo create observer --private --source=. --remote=origin --push
if errorlevel 1 (
  echo.
  echo  repo may exist already, pushing to existing remote...
  git push -u origin main
)
echo.
echo  Done. Opening repo page.
echo  Go to the Actions tab, wait ~3 min, download Artifacts / Observer-tipa
"C:\Program Files\GitHub CLI\gh.exe" repo view --web
pause