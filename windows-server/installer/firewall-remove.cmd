@echo off
setlocal
REM Removes Griffin Stream inbound firewall rules. Must run elevated.

netsh advfirewall firewall delete rule name="Griffin Stream Server (TCP 8888)" >nul 2>&1
netsh advfirewall firewall delete rule name="Griffin Stream Server (UDP 8889)" >nul 2>&1
REM Legacy display name from older installs (single rule, any protocol/port).
netsh advfirewall firewall delete rule name="Griffin Stream Server" >nul 2>&1

exit /b 0
