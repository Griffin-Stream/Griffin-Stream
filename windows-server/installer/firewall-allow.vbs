' Adds Griffin Stream inbound firewall rules (TCP 8888 + UDP 8889).
' Run elevated. Window style 0 = hidden (no console flash).
Option Explicit
Dim sh
Set sh = CreateObject("WScript.Shell")
sh.Run "netsh advfirewall firewall delete rule name=""Griffin Stream Server (TCP 8888)""", 0, True
If sh.Run("netsh advfirewall firewall add rule name=""Griffin Stream Server (TCP 8888)"" dir=in action=allow protocol=TCP localport=8888 profile=any", 0, True) <> 0 Then
  WScript.Quit 1
End If
sh.Run "netsh advfirewall firewall delete rule name=""Griffin Stream Server (UDP 8889)""", 0, True
If sh.Run("netsh advfirewall firewall add rule name=""Griffin Stream Server (UDP 8889)"" dir=in action=allow protocol=UDP localport=8889 profile=any", 0, True) <> 0 Then
  WScript.Quit 1
End If
WScript.Quit 0
