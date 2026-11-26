@echo off
title TunSpot Windows CMD Installer
powershell -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; irm https://raw.githubusercontent.com/sosisbandari33-del/TunSpot/main/install.ps1 | iex"
