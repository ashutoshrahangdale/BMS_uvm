@echo off
rem  clean.bat -- remove everything compile.bat / run.bat created.
rem  modelsim.ini and the sources are never touched.
setlocal
cd /d "%~dp0..\.."
for %%D in (work logs waves ucdb) do if exist "%%D" rmdir /s /q "%%D"
for %%F in (transcript vsim.wlf vsim_stacktrace.txt *.vcd *.wlf) do if exist "%%F" del /q "%%F"
echo [clean] removed work, logs, waves, ucdb, transcripts.
exit /b 0
