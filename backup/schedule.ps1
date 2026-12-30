# Create (or update) the daily backup task in Windows Task Scheduler. No admin rights needed:
#   pwsh -File backup\schedule.ps1
# To remove it: Unregister-ScheduledTask -TaskName 'pilab backup'
$script = (Join-Path $PSScriptRoot 'backup.sh') -replace '\\', '/'
# conhost --headless stops a console window appearing. The full path avoids WSL's bash.
$action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\conhost.exe" `
    -Argument "--headless `"$env:ProgramFiles\Git\bin\bash.exe`" -l `"$script`""
$trigger = New-ScheduledTaskTrigger -Daily -At 13:00
# StartWhenAvailable: if the PC was off at 13:00, run when it is next on.
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskName 'pilab backup' -Description 'Copies app data from flircpi to ~/.pilab/backups' `
    -Action $action -Trigger $trigger -Settings $settings -Force | Select-Object TaskName, State
