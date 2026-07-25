@echo off
setlocal
REM Adds inbound Windows Firewall rules for Griffin Stream Server.
REM   TCP 8888  - phone Connect / streaming
REM   UDP 8889  - LAN discovery ("Find PCs")
REM Must run elevated (installer UAC, or "Allow phone connections" in the GUI).

netsh advfirewall firewall delete rule name="Griffin Stream Server (TCP 8888)" >nul 2>&1
netsh advfirewall firewall add rule name="Griffin Stream Server (TCP 8888)" dir=in action=allow protocol=TCP localport=8888 profile=any
if errorlevel 1 exit /b 1

netsh advfirewall firewall delete rule name="Griffin Stream Server (UDP 8889)" >nul 2>&1
netsh advfirewall firewall add rule name="Griffin Stream Server (UDP 8889)" dir=in action=allow protocol=UDP localport=8889 profile=any
if errorlevel 1 exit /b 1

exit /b 0
