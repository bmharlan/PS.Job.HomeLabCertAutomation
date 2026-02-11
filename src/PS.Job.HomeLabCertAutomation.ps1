<#
--------------------------------------------------------------------------------------------------------------
NAME: PS.Job.HomeLabCertAutomation.ps1

FILE NAME: PS.Job.HomeLabCertAutomation.ps1

PURPOSE:  To automate the process of applying the wildcard TLS certifcate to both PiHole and ProxMox hosts from Pfsense

EventIDs:

Terminating Errors:

1001 - Unable to load functions
1002 - Unable to load config file
1003 - Unable to create temp directory for local certs
1004 - Job Failed
1005 - Failure to establish SFTP session
1006 - Failure to establish SSH session
1007 - Unable to copy SFTP files
1008 - Unable to combine files into PEM file

REQUIRES POSH-SSH MODULE FROM PSGALLERY

--------------------------------------------------------------------------------------------------------------
#>

[CmdletBinding()] 
param(
    [parameter(Mandatory = $false, Position = 0)]
    [switch]$logOnly
)

Write-Verbose -Message "[$((Get-Date).ToUniversalTime().ToString("HH:mm:ss"))]: Starting script $($MyInvocation.MyCommand). Loading dependencies"

# get the name of the job from the filename of the script
$fileInfo = [System.IO.FileInfo]::new($PSCommandPath)
$scriptRoot = $fileInfo.Directory.FullName
$jobName = $fileInfo.BaseName
$logDirectory = $scriptRoot.Replace('\PsJobs', '\PsLogs')
$logOnlyFilePath = Join-Path -Path $logDirectory -ChildPath "$jobName.LogOnly.txt"


# Create standard event log codes
$eventIdJobStarted = 1000
$eventMessageJobStarted = "Job Started"
$eventJobCompleted = 2000
$eventMessageJobCompleted = "Job Completed"
$eventIdLogOnly = 1100
$eventIdSummary = 1200
$remoteSshCommand = 1300

Write-Eventlog -LogName Application -Source $jobName -EntryType Information -EventId $eventIdJobStarted -Message $eventMessageJobStarted
if ($logOnly) {
    $message = "LogOnly = True"
    Write-Eventlog -LogName Application -Source $jobName -EntryType Information -EventId $eventIdLogOnly -Message $message
    if (-not (Test-Path -Path $logOnlyFilePath)) {
        try {
            New-Item $logOnlyFilePath | Out-Null
        }
        catch {
            $eventLogMessage = "Unable to create the LogOnly file for $jobName. Error {0}" -f $_.Exception.Message
            Write-EventLog -LogName Application -Source $jobName -EventId $eventIdLogOnly -Message $eventLogMessage
            exit 1
        }
    }
    else {
        New-Item $logOnlyFilePath -Force | Out-Null
    }
}

# Job has Started. Load the required functions and config files.

# Load Functions
$functionsFilePath = "{0}\Functions" -f $scriptRoot
try {
    Get-ChildItem -Path $functionsFilePath | ForEach-Object { . $_.FullName }
}
catch {
    $eventLogMessage = 'Unable to load functions file info from {0}. Error {1}' -f $functionsFilePath, $_.Exception.Message
    Write-EventLog -LogName Application -Source $jobName -EventId 1001 -Message $eventLogMessage
    exit 1  
}

# Load Config file
$jobConfigFilePath = "{0}\PS.Job.HomeLabCertAutomation.json" -f $scriptRoot
try {
    $config = Get-Content -Path $jobConfigFilePath -ErrorAction Stop | ConvertFrom-Json
}
catch {
    $eventLogMessage = 'Unable to load configuration file info from {0}. Error {1}' -f $jobConfigFilePath, $_.Exception.Message
    Write-EventLog -LogName Application -Source $jobName -EventId 1002 -Message $eventLogMessage
    exit 1
}

# Create local temp directories for handling SSL Certificate combinations
$tempCertDirectoryName = "HomeLabCerts"
$tempCertPath = "{0}\{1}\" -f $scriptRoot, $tempCertDirectoryName
if (-not(Test-Path -Path $tempCertPath)) {
    try {
        New-Item -Path $tempCertPath -ItemType Directory -ErrorAction Stop | Out-Null
    }
    catch {
        $eventLogMessage = "Temp cert path does not exist. Unable to create temp directory at {0}. Error {1}" -f $tempCertPath, $_.Exception.Message
        Write-EventLog -LogName Application -Source $jobName -EventId 1003 -Message $eventLogMessage
        exit 1
    }
}


Write-Verbose -Message "[$((Get-Date).ToUniversalTime().ToString("HH:mm:ss"))]: Creating configurations to be used for remote hosts"

# Set host configurations
# The auto pass variables are needed for posh-ssh automation.
# They are not used for authentication. They are there to prevent interactive auth for automation purposes.
# The SSH Keys are used for authentication
# PfSense config
$pfSenseHost = $config.hosts.pfsense.ip
$pfSenseUser = $config.hosts.pfsense.ssh.user
$pfSenseKeyFile = $config.hosts.pfsense.ssh.key
$pfSenseAutoPass = ConvertTo-SecureString -String $($config.hosts.pfsense.ssh.autopass) -AsPlainText -Force
$pfSenseCrtPath = $config.hosts.pfsense.ssh.crtpath
$pfSenseCrtKeyPath = $config.hosts.pfsense.ssh.crtkeypath



# PiHole config
$piHoleHost = $config.hosts.pihole.ip
$piHoleUser = $config.hosts.pihole.ssh.user
$piHoleKeyFile = $config.hosts.pihole.ssh.key
$piHoleAutoPass = ConvertTo-SecureString -String $($config.hosts.pihole.ssh.autopass) -AsPlainText -Force
$piHoleCrtPath = $config.hosts.pihole.ssh.crtpath


# Proxmox config
$proxMoxHost = $config.hosts.proxmox.ip
$proxMoxUser = $config.hosts.proxmox.ssh.user
$proxMoxKeyFile = $config.hosts.proxmox.ssh.key
$proxMoxAutoPass = ConvertTo-SecureString -String $($config.hosts.proxmox.ssh.autopass) -AsPlainText -Force
$proxmoxCrtPath = $config.hosts.proxmox.ssh.crtpath



# Create functions as needed
# create ssh/sftp sessions with hosts
# create sftp sessions for required hosts. throw error if any connections fail as all are needed.
# Setup credential param that will be needed for connections
$pfSenseCredential = [pscredential]::new($pfSenseUser, $pfSenseAutoPass)
$piholeCredential = [pscredential]::new($piHoleUser, $piHoleAutoPass)
$proxmoxCredential = [pscredential]::new($proxMoxUser, $proxMoxAutoPass)

$failed = $false

Write-Verbose -Message "[$((Get-Date).ToUniversalTime().ToString("HH:mm:ss"))]: Starting primary work with remote hosts and certificate files"

try {
    try {
        if (-not($logOnly)) {
            $pfsenseSftpSession = New-SFTPSession -ComputerName $pfSenseHost -Credential $pfSenseCredential -KeyFile $pfSenseKeyFile -AcceptKey -ErrorAction Stop
            $piholeSftpSession = New-SFTPSession -ComputerName $piHoleHost -Credential $piholeCredential -KeyFile $piHoleKeyFile -AcceptKey -ErrorAction Stop
            $proxmoxSftpSession = New-SFTPSession -ComputerName $proxMoxHost -Credential $proxmoxCredential -KeyFile $proxMoxKeyFile -AcceptKey -ErrorAction Stop
        }
        else {
            $logMsg = "LogOnly=TRUE: Would create SFTP sessions with HOSTS: {0}, {1}, {2}" -f $pfSenseHost, $piHoleHost, $proxMoxHost
            $logMsg | Out-File -FilePath $logOnlyFilePath -Append
        }

    }
    catch {
        $errMsg = $_.Exception.Message
        $eventLogMessage = "Failed to establish SFTP session with required hosts. ERROR: {0}" -f $errMsg
        Write-EventLog -LogName Application -Source $jobName -EventId 1005 -Message $eventLogMessage -EntryType Error
        throw
    }

    try {
        if (-not($logOnly)) {
            Get-SFTPItem -SessionId $pfsenseSftpSession.sessionid -Path $pfSenseCrtPath -Destination $tempCertPath -ErrorAction Stop
            Get-SFTPItem -SessionId $pfsenseSftpSession.sessionid -Path $pfSenseCrtKeyPath -Destination $tempCertPath -ErrorAction Stop   
        }
        else {
            $logMsg = "LogOnly=TRUE: Would grab CRT and KEY file from $pfSenseHost and place at $tempCertPath"
            $logMsg | Out-File $logOnlyFilePath -Append
        }
    }
    catch {
        $errMsg = $_.Exception.Message
        $eventLogMessage = "Failed to copy CRT and KEY files from $pfSenseHost. ERROR: {0}" -f $errMsg
        Write-EventLog -LogName Application -Source $jobName -EventId 1007 -Message $eventLogMessage -EntryType Error
        throw
    }

    <#Will create a helper function to combine the crt and key file into single PEM file here.#>
    try {
        $localCrtPath = Join-Path -Path $tempCertPath -ChildPath $([System.IO.Path]::GetFileName($pfSenseCrtPath))
        $localKeyPath = Join-Path -Path $tempCertPath -ChildPath $([System.IO.Path]::GetFileName($pfSenseCrtKeyPath))
        $localPemPath = $localCrtPath -replace '.crt', '.pem'
        if (-not($logOnly)) {
            Join-BnsCrtKeyToPem -CrtPath $localCrtPath -KeyPath $localKeyPath -PemPath $localPemPath -ErrorAction Stop
        }
        else {
            $logMsg = "LogOnly=TRUE: Would combine $localCrtPath and $localKeyPath into $localPemPath"
            $logMsg | Out-File $logOnlyFilePath -Append 
        }

    }
    catch {
        $errMsg = $_.Exception.Message
        $eventLogMessage = "Failed to combine crt and key file into pem file. ERROR: {0}" -f $errMsg
        Write-EventLog -LogName Application -Source $jobName -EventId 1008 -Message $eventLogMessage -EntryType Error
        throw

    }
    # copy over the pem file to remote hosts
    try {
        if (-not($logOnly)) {
            Set-SFTPItem -SessionId $piholeSftpSession.sessionid -Path $localPemPath -Destination $piHoleCrtPath -Force -ErrorAction Stop
            Set-SFTPItem -SessionId $proxmoxSftpSession.sessionid -Path $localPemPath -Destination $proxmoxCrtPath -Force -ErrorAction Stop
        }
        else {
            $logMsg = "LogOnly=TRUE: Would copy new PEM file over to HOSTS: {0}, {1}" -f $piHoleHost, $proxMoxHost
            $logMsg | Out-File $logOnlyFilePath -Append
        }
    }
    catch {
        $errMsg = $_.Exception.Message
        $eventLogMessage = "Failed to copy PEM file over to HOSTS: {0}, {1}. ERROR: {2}" -f $piHoleHost, $proxMoxHost, $errMsg
        Write-EventLog -LogName Application -Source $jobName -EventId 1007 -Message $eventLogMessage -EntryType Error
        throw
    }
    # setup remote SSH sessions
    try {
        if (-not($logOnly)) {
            $piHoleSshSession = New-SSHSession -ComputerName $piHoleHost -Credential $piholeCredential -KeyFile $piHoleKeyFile -AcceptKey -ErrorAction Stop
            $proxmoxSshSession = New-SSHSession -ComputerName $proxMoxHost -Credential $proxmoxCredential -KeyFile $proxMoxKeyFile -AcceptKey -ErrorAction Stop
        }
        else {
            $logMsg = "LogOnly=TRUE: Would run remote commands on HOSTS: {0}, {1}" -f $piHoleHost, $proxMoxHost
            $logMsg | Out-File $logOnlyFilePath -Append  
        }
    }
    catch {
        $errMsg = $_.Exception.Message
        $eventLogMessage = "Failed to setup SSH sessions with HOSTS: {0}, {1}. ERROR: {2}" -f $piHoleHost, $proxMoxHost, $errMsg
        Write-EventLog -LogName Application -Source $jobName -EventId 1006 -Message $eventLogMessage -EntryType Error
        throw
    }

    try {
        if (-not($logOnly)) {
            # Run remote commands on remote hosts
            $piHoleSshResult = Invoke-SSHCommand -SessionId $piHoleSshSession.sessionid -Command "systemctl restart pihole-FTL" -ErrorAction Stop
            $proxmoxSshResult = Invoke-SSHCommand -SessionId $proxmoxSshSession.sessionid -Command "systemctl restart pveproxy" -ErrorAction Stop
        }
        else {
            $logMsg = "LogOnly=TRUE: Would run remote commands on remote HOSTS: {0}, {1}" -f $proxMoxHost, $piHoleHost
            $logMsg | Out-File $logOnlyFilePath -Append
        }

        if ($piHoleSshResult -and $piHoleSshResult.ExitStatus -ne 0) {
            $eventLogMessage = "Remote command failed on HOST: {0}" -f $piHoleHost
            Write-EventLog -LogName Application -Source $jobName -EventId $remoteSshCommand -Message $eventLogMessage -EntryType Warning
        }

        if ($proxmoxSshResult -and $proxmoxSshResult.ExitStatus -ne 0) {
            $eventLogMessage = "Remote command failed on HOST: {0}" -f $proxMoxHost
            Write-EventLog -LogName Application -Source $jobName -EventId $remoteSshCommand -Message $eventLogMessage -EntryType Warning
        }
    }
    catch {
        $errMsg = $_.Exception.Message
        $eventLogMessage = "Failed to execute remote SSH commands. ERROR: {0}" -f $errMsg
        Write-EventLog -LogName Application -Source $jobName -EventId $remoteSshCommand -Message $eventLogMessage -EntryType Warning
    }
}
catch {
    $failed = $true
}
finally {
    Write-Verbose -Message "[$((Get-Date).ToUniversalTime().ToString("HH:mm:ss"))]: Cleaning up"
    # clean up local temp certificate directories and files along with any open sessions
    if ($pfsenseSftpSession) { Remove-SFTPSession -SessionId $pfsenseSftpSession.sessionid | Out-Null }
    if ($piholeSftpSession) { Remove-SFTPSession -SessionId $piholeSftpSession.sessionid | Out-Null }
    if ($proxmoxSftpSession) { Remove-SFTPSession -SessionId $proxmoxSftpSession.sessionid | Out-Null }
    if ($piHoleSshSession) { Remove-SSHSession -SessionId $piHoleSshSession.sessionid | Out-Null }
    if ($proxmoxSshSession) { Remove-SSHSession -SessionId $proxmoxSshSession.sessionid | Out-Null }
    if ($logOnly) {
        $logMsg = "LogOnly=TRUE: Job completed"
        $logMsg | Out-File $logOnlyFilePath -Append
    }
    if (Test-Path -Path $tempCertPath) { Remove-Item -Path $tempCertPath -Recurse }
    if ($failed) {
        $eventLogMessage = "Job failure"
        Write-EventLog -LogName Application -Source $jobName -EventId 1004 -Message $eventLogMessage -EntryType Error
        exit 1
    }
    else {
        Write-EventLog -LogName Application -Source $jobName -EventId $eventJobCompleted -Message $eventMessageJobCompleted
        $msg = "Job completed successfully. crt and key files from pfsense were merged into single PEM and placed on pihole and proxmox hosts."
        Write-EventLog -LogName Application -Source $jobName -EventId $eventIdSummary -Message $msg
    }
}