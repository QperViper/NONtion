@echo off
rem NONtion v1.0.0
rem Doble clic: la primera vez instala y configura NONtion; despues muestra un menu (abrir, modo, sincronizar...).
rem No necesita permisos de administrador. Si Node.js no esta instalado, descarga uno portatil a la carpeta runtime\.
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\nontion.ps1" %*
if errorlevel 1 pause
