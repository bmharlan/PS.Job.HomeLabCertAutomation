function Join-BnsCrtKeyToPem {
    [CmdletBinding()]
    param (
        [parameter(
            Mandatory = $true,
            HelpMessage = "Path to .crt file"
        )]
        [string]$CrtPath,

        [parameter(
            Mandatory = $true,
            HelpMessage = "Path to .key file"
        )]
        [string]$KeyPath,

        [parameter(
            Mandatory = $true,
            HelpMessage = "Path for .pem output file"
        )]
        [string]$PemPath

    )

    # check that files exist.
    if (-not(Test-Path -Path $CrtPath) -or -not(Test-Path -Path $KeyPath)) {
        $errMsg = ".crt or .key file not found"
        throw $errMsg
    }

    # Get content of files
    $certContent = Get-Content -Path $CrtPath -Raw
    $keyContent = Get-Content -Path $KeyPath -Raw

    # Combine the two files into the pem file
    $combinedPem = "{0}$([System.Environment]::NewLine){1}" -f $certContent.Trim(), $keyContent.Trim()

    # Output pem file
    try {
        $combinedPem | Out-File -FilePath $PemPath -Encoding ascii -Force -ErrorAction Stop
    }
    catch {
        $errMsg = $_.Exception.Message
        throw $errMsg
    }
    
}