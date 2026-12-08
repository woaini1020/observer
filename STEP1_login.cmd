@echo off
chcp 65001 >nul
title STEP 1 - GitHub login
echo ============================================
echo  STEP 1 : login to GitHub (one time only)
echo ============================================
echo.
echo  When you see:  Authenticate Git with your GitHub credentials? (Y/n)
echo  just press  y  then Enter.
echo.
echo  Then gh prints a ONE-TIME CODE like  ABCD-1234
echo  and opens your browser. Paste the code there,
echo  click Authorize, and come back here.
echo.
pause
"C:\Program Files\GitHub CLI\gh.exe" auth login --hostname github.com --git-protocol https --web
echo.
echo ---- status ----
"C:\Program Files\GitHub CLI\gh.exe" auth status
echo.
echo If it says "Logged in to github.com", close this window
echo and double-click STEP2_build.cmd
pause