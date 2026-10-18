@echo off
rem Builds every page once and reports the ones that fail. Changes nothing.
"%~dp0Perch.exe" --selftest-ui
