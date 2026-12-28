@echo off
if not exist "%~dp0data" mkdir "%~dp0data"
> "%~dp0data\stop.request" echo stop
> "%~dp0data\watcher-stop.request" echo stop
