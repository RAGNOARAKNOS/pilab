# Create (or update) the backup tasks in Windows Task Scheduler. No admin rights needed:
#   pwsh -File backup\schedule.ps1
# To remove them: 'pilab backup', 'pilab offsite' | ForEach-Object { Unregister-ScheduledTask -TaskName $_ }
function Register-PilabTask($Name, $Description, $File, $Trigger) {
    $script = (Join-Path $PSScriptRoot $File) -replace '\\', '/'
    $output = "/tmp/$($Name -replace ' ', '-').txt" # that is %TEMP%; holds the last run's full output
    # conhost --headless stops a console window appearing. The full path avoids WSL's bash.
    # Output must go to a file: without a window, programs that print can fail or lose text.
    $action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\conhost.exe" `
        -Argument "--headless `"$env:ProgramFiles\Git\bin\bash.exe`" -lc `"bash '$script' >$output 2>&1 </dev/null`""
    # StartWhenAvailable: if the PC was off at the set time, run when it is next on.
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit (New-TimeSpan -Minutes 30) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $Name -Description $Description `
        -Action $action -Trigger $Trigger -Settings $settings -Force | Select-Object TaskName, State
}
Register-PilabTask 'pilab backup' 'Copies app data from flircpi to ~/.pilab/backups' 'backup.sh' `
    (New-ScheduledTaskTrigger -Daily -At 13:00)
Register-PilabTask 'pilab offsite' 'Saves ~/.pilab and the pilab project as a zip in Dropbox' 'offsite.sh' `
    (New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At 14:00)
