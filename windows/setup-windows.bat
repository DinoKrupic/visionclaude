@echo off
:: Kører setup som administrator
powershell -Command "Start-Process powershell -Verb RunAs -ArgumentList '-NoExit','-ExecutionPolicy','Bypass','-File','%~dp0setup-windows.ps1'"
