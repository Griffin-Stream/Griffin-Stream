' Removes Griffin Stream inbound firewall rules. Run elevated. Hidden (no console).
Option Explicit
Dim sh
Set sh = CreateObject("WScript.Shell")
sh.Run "netsh advfirewall firewall delete rule name=""Griffin Stream Server (TCP 8888)""", 0, True
sh.Run "netsh advfirewall firewall delete rule name=""Griffin Stream Server (UDP 8889)""", 0, True
' Legacy display name from older installs.
sh.Run "netsh advfirewall firewall delete rule name=""Griffin Stream Server""", 0, True
WScript.Quit 0
