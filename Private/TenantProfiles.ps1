$script:TenantProfilePath = Join-Path $HOME '.intui_tenants.json'

function Get-InTUITenantProfiles {
    <#
    .SYNOPSIS
        Loads saved tenant profiles from disk.
    #>
    [CmdletBinding()]
    param()

    if (-not (Test-Path $script:TenantProfilePath)) {
        return @()
    }

    try {
        $content = Get-Content $script:TenantProfilePath -Raw | ConvertFrom-Json
        return @($content | Where-Object { $_ })
    }
    catch {
        Write-InTUILog -Level 'WARN' -Message "Failed to load tenant profiles: $($_.Exception.Message)"
        return @()
    }
}

function Save-InTUITenantProfile {
    <#
    .SYNOPSIS
        Saves the current connection as a tenant profile.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$Label
    )

    if (-not $script:Connected) {
        Show-InTUIWarning "Not connected. Connect first before saving a profile."
        return
    }

    $profiles = @(Get-InTUITenantProfiles)

    if (-not $Label) {
        $Label = Read-InTUITextInput -Message "[blue]Profile label[/]" -DefaultAnswer $script:TenantId
    }

    $existing = $profiles | Where-Object { $_.TenantId -eq $script:TenantId -and $_.Environment -eq $script:CloudEnvironment }
    if ($existing) {
        $existing.Label = $Label
        $existing.Account = $script:Account
        $existing.LastUsed = (Get-Date).ToString('yyyy-MM-dd HH:mm')
    }
    else {
        $profiles += [PSCustomObject]@{
            Label       = $Label
            TenantId    = $script:TenantId
            Account     = $script:Account
            Environment = $script:CloudEnvironment
            LastUsed    = (Get-Date).ToString('yyyy-MM-dd HH:mm')
        }
    }

    try {
        ConvertTo-Json -InputObject @($profiles) -Depth 5 | Set-Content $script:TenantProfilePath -Encoding UTF8
        Write-InTUILog -Message "Tenant profile saved" -Context @{ Label = $Label; TenantId = $script:TenantId }
        Show-InTUISuccess "Profile '$Label' saved."
    }
    catch {
        Show-InTUIError "Failed to save profile: $($_.Exception.Message)"
        Write-InTUILog -Level 'ERROR' -Message "Failed to save tenant profile: $($_.Exception.Message)"
    }
}

function Remove-InTUITenantProfile {
    <#
    .SYNOPSIS
        Removes a saved tenant profile.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$TenantId,

        [Parameter(Mandatory)]
        [string]$Environment
    )

    $profiles = @(Get-InTUITenantProfiles)
    $profiles = @($profiles | Where-Object { -not ($_.TenantId -eq $TenantId -and $_.Environment -eq $Environment) })

    try {
        ConvertTo-Json -InputObject @($profiles) -Depth 5 | Set-Content $script:TenantProfilePath -Encoding UTF8
        Write-InTUILog -Message "Tenant profile removed" -Context @{ TenantId = $TenantId }
    }
    catch {
        Write-InTUILog -Level 'ERROR' -Message "Failed to remove tenant profile: $($_.Exception.Message)"
    }
}

function Show-InTUITenantSwitcher {
    <#
    .SYNOPSIS
        Shows saved tenant profiles for quick switching.
    #>
    [CmdletBinding()]
    param()

    Clear-Host
    Show-InTUIHeader
    Show-InTUIBreadcrumb -Path @('Home', 'Tenant Profiles')

    $profiles = @(Get-InTUITenantProfiles)

    if ($profiles.Count -eq 0) {
        Show-InTUIInfo "No saved tenant profiles yet. Save the current tenant to create one."
    }

    $choices = @()
    foreach ($tenantProfile in $profiles) {
        $current = if ($tenantProfile.TenantId -eq $script:TenantId -and $tenantProfile.Environment -eq $script:CloudEnvironment) { ' [green](current)[/]' } else { '' }
        $envLabel = if ($script:CloudEnvironments[$tenantProfile.Environment]) { $script:CloudEnvironments[$tenantProfile.Environment].Label } else { $tenantProfile.Environment }
        $choices += "$(ConvertTo-InTUISafeMarkup -Text $tenantProfile.Label) [grey]| $envLabel | $($tenantProfile.Account) | Last: $($tenantProfile.LastUsed)[/]$current"
    }

    $menuChoices = @('Save Current Tenant', 'Back')
    if ($profiles.Count -gt 0) {
        $choiceMap = Get-InTUIChoiceMap -Choices $choices
        $menuChoices = @($choiceMap.Choices + '─────────────' + 'Save Current Tenant' + 'Remove Saved Profile' + 'Back')
    }

    $selection = Show-InTUIMenu -Title "[blue]Tenant Profiles[/]" -Choices $menuChoices

    if (-not $selection -or $selection -eq 'Back') { return }

    if ($selection -eq 'Save Current Tenant') {
        Save-InTUITenantProfile
        Read-InTUIKey
        return
    }

    if ($selection -eq 'Remove Saved Profile' -and $profiles.Count -gt 0) {
        $removeChoices = @($choiceMap.Choices + '─────────────' + 'Cancel')
        $toRemoveSelection = Show-InTUIMenu -Title "[yellow]Select profile to remove[/]" -Choices $removeChoices
        if (-not $toRemoveSelection -or $toRemoveSelection -eq 'Cancel' -or $toRemoveSelection -eq '─────────────') {
            return
        }

        $removeIdx = $choiceMap.IndexMap[$toRemoveSelection]
        if ($null -ne $removeIdx -and $removeIdx -lt $profiles.Count) {
            $toRemove = $profiles[$removeIdx]
            $confirm = Show-InTUIConfirm -Message "[yellow]Remove saved profile '$(ConvertTo-InTUISafeMarkup -Text $toRemove.Label)'?[/]"
            if ($confirm) {
                Remove-InTUITenantProfile -TenantId $toRemove.TenantId -Environment $toRemove.Environment
                Show-InTUISuccess "Profile '$($toRemove.Label)' removed."
                Read-InTUIKey
            }
        }
        return
    }

    $idx = $choiceMap.IndexMap[$selection]
    if ($null -ne $idx -and $idx -lt $profiles.Count) {
        $selected = $profiles[$idx]

        if ($selected.TenantId -eq $script:TenantId -and $selected.Environment -eq $script:CloudEnvironment) {
            Show-InTUIWarning "Already connected to this tenant."
            Read-InTUIKey
            return
        }

        Write-InTUILog -Message "Switching tenant via profile" -Context @{ Label = $selected.Label; TenantId = $selected.TenantId; Environment = $selected.Environment }

        $null = Disconnect-MgGraph -ErrorAction SilentlyContinue
        $script:Connected = $false
        $connected = Connect-InTUI -TenantId $selected.TenantId -Environment $selected.Environment

        if ($connected) {
            $selected.LastUsed = (Get-Date).ToString('yyyy-MM-dd HH:mm')
            $selected.Account = $script:Account
            ConvertTo-Json -InputObject @($profiles) -Depth 5 | Set-Content $script:TenantProfilePath -Encoding UTF8
        }
        else {
            # Leave the error on screen; the main menu clears it
            Read-InTUIKey
        }
    }
}

function Show-InTUITenantHealthSummary {
    <#
    .SYNOPSIS
        Shows a quick health summary of the connected tenant.
    #>
    [CmdletBinding()]
    param()

    Clear-Host
    Show-InTUIHeader
    Show-InTUIBreadcrumb -Path @('Home', 'Tenant Health')

    $data = Show-InTUILoading -Title "[blue]Loading tenant health...[/]" -ScriptBlock {
        @{
            Org        = @((Invoke-InTUIGraphRequest -Uri '/organization?$select=displayName,verifiedDomains').value)[0]
            Overview   = Invoke-InTUIGraphRequest -Uri '/deviceManagement/managedDeviceOverview' -Beta
            Compliance = Invoke-InTUIGraphRequest -Uri '/deviceManagement/deviceCompliancePolicyDeviceStateSummary' -Beta
        }
    }

    if ($null -eq $data.Org -and $null -eq $data.Overview -and $null -eq $data.Compliance) {
        Show-InTUIWarning "Could not load tenant health. Check your connection and permissions."
        Read-InTUIKey
        return
    }

    $domain = ($data.Org.verifiedDomains | Where-Object { $_.isDefault }).name
    $compliance = $data.Compliance

    # Same basis as Compliance Overview: devices that were evaluated
    $evaluated = [int]$compliance.compliantDeviceCount + [int]$compliance.nonCompliantDeviceCount +
                 [int]$compliance.inGracePeriodCount + [int]$compliance.errorDeviceCount
    $rateText = if ($evaluated -gt 0) {
        $rate = [math]::Round(([int]$compliance.compliantDeviceCount / $evaluated) * 100, 1)
        $rateColor = if ($rate -ge 90) { 'green' } elseif ($rate -ge 70) { 'yellow' } else { 'red' }
        "[$rateColor]${rate}%[/]"
    }
    else { '[grey]N/A[/]' }

    $content = @"
[grey]Organization:[/]     [white]$(ConvertTo-InTUISafeMarkup -Text ($data.Org.displayName ?? 'N/A'))[/]
[grey]Default Domain:[/]   [white]$($domain ?? 'N/A')[/]
[grey]Enrolled Devices:[/] [white]$($data.Overview.enrolledDeviceCount ?? 'N/A')[/]
[grey]Compliance Rate:[/]  $rateText
[grey]  Compliant:[/]      [green]$($compliance.compliantDeviceCount ?? 'N/A')[/]
[grey]  Non-compliant:[/]  [red]$($compliance.nonCompliantDeviceCount ?? 'N/A')[/]
[grey]  Grace period:[/]   [yellow]$($compliance.inGracePeriodCount ?? 'N/A')[/]
[grey]  Error:[/]          [red]$($compliance.errorDeviceCount ?? 'N/A')[/]
"@

    Show-InTUIPanel -Title "[blue]Tenant Health[/]" -Content $content -BorderColor Blue
    Read-InTUIKey
}
