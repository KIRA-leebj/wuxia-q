$j = Get-Content 'C:\Users\leebj\AppData\Local\Temp\a1.json' -Raw | ConvertFrom-Json
$j.attachment.prompt
