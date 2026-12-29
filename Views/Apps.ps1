function Show-InTUIAppsView {
    <#
    .SYNOPSIS
        Displays the Apps management view mimicking the Intune Apps blade.
    #>
    [CmdletBinding()]
    param()

    $exitView = $false

    while (-not $exitView) {
        Clear-Host
        Show-InTUIHeader
        Show-InTUIBreadcrumb -Path @('Home', 'Apps')

        $appChoices = @(
            'All Apps',
            'Windows Apps',
            'iOS/iPadOS Apps',
            'macOS Apps',
            'Android Apps',
            'Web Apps',
            'Microsoft 365 Apps',
            'App Protection & VPP',
            'App Install Status Monitor',
            'Bulk Assign Apps',
            'Search Apps',
            '-------------',
            'Back to Home'
        )

        $selection = Show-InTUIMenu -Title "[green]Apps[/]" -Choices $appChoices

        Write-InTUILog -Message "Apps view selection" -Context @{ Selection = $selection }

        switch ($selection) {
            'All Apps' {
                Show-InTUIAppList
            }
            'Windows Apps' {
                Show-InTUIAppList -PlatformFilter 'windows'
            }
            'iOS/iPadOS Apps' {
                Show-InTUIAppList -PlatformFilter 'ios'
            }
            'macOS Apps' {
                Show-InTUIAppList -PlatformFilter 'macos'
            }
            'Android Apps' {
                Show-InTUIAppList -PlatformFilter 'android'
            }
            'Web Apps' {
                Show-InTUIAppList -TypeFilter 'webApp'
            }
            'Microsoft 365 Apps' {
                Show-InTUIAppList -TypeFilter 'officeSuite'
            }
            'App Protection & VPP' {
                Show-InTUIAppProtectionView
            }
            'App Install Status Monitor' {
                Show-InTUIAppInstallStatusMonitor
            }
            'Bulk Assign Apps' {
                Invoke-InTUIBulkAppAssignment
            }
            'Search Apps' {
                $searchTerm = Read-InTUITextInput -Message "[green]Search apps by name[/]"
                if ($searchTerm) {
                    Write-InTUILog -Message "Searching apps" -Context @{ SearchTerm = $searchTerm }
                    Show-InTUIAppList -SearchTerm $searchTerm
                }
            }
            'Back to Home' {
                $exitView = $true
            }
            default {
                continue
            }
        }
    }
}

function Show-InTUIAppList {
    <#
    .SYNOPSIS
        Displays a list of managed apps with filtering.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$PlatformFilter,

        [Parameter()]
        [string]$TypeFilter,

        [Parameter()]
        [string]$SearchTerm
    )

    $exitList = $false
    $pageState = New-InTUIPaginationState

    while (-not $exitList) {
        Clear-Host
        Show-InTUIHeader

        $breadcrumb = @('Home', 'Apps')
        if ($PlatformFilter) { $breadcrumb += "$PlatformFilter Apps" }
        elseif ($TypeFilter) { $breadcrumb += "$TypeFilter" }
        elseif ($SearchTerm) { $breadcrumb += "Search: $SearchTerm" }
        else { $breadcrumb += 'All Apps' }
        Show-InTUIBreadcrumb -Path $breadcrumb

        $filter = @()
        if ($SearchTerm) {
            $safe = ConvertTo-InTUISafeFilterValue -Value $SearchTerm
            $filter += "contains(displayName,'$safe')"
        }
        elseif ($PlatformFilter) {
            switch ($PlatformFilter) {
                'windows' {
                    $filter += "(isof('microsoft.graph.win32LobApp') or isof('microsoft.graph.winGetApp') or isof('microsoft.graph.windowsMobileMSI') or isof('microsoft.graph.windowsUniversalAppX') or isof('microsoft.graph.windowsMicrosoftEdgeApp') or isof('microsoft.graph.windowsStoreApp'))"
                }
                'ios' {
                    $filter += "(isof('microsoft.graph.iosVppApp') or isof('microsoft.graph.iosStoreApp') or isof('microsoft.graph.iosLobApp') or isof('microsoft.graph.managedIOSStoreApp'))"
                }
                'macos' {
                    $filter += "(isof('microsoft.graph.macOSLobApp') or isof('microsoft.graph.macOSDmgApp') or isof('microsoft.graph.macOSPkgApp') or isof('microsoft.graph.macOSMicrosoftEdgeApp'))"
                }
                'android' {
                    $filter += "(isof('microsoft.graph.androidStoreApp') or isof('microsoft.graph.androidLobApp') or isof('microsoft.graph.managedAndroidStoreApp') or isof('microsoft.graph.androidManagedStoreApp'))"
                }
            }
        }
        elseif ($TypeFilter -eq 'webApp') {
            $filter += "isof('microsoft.graph.webApp')"
        }
        elseif ($TypeFilter -eq 'officeSuite') {
            $filter += "isof('microsoft.graph.officeSuiteApp')"
        }

        $params = @{
            Uri      = '/deviceAppManagement/mobileApps'
            Beta     = $true
            PageSize = 25
            Select   = 'id,displayName,description,publisher,createdDateTime,lastModifiedDateTime'
        }

        if ($filter.Count -gt 0) {
            $params['Filter'] = $filter -join ' and '
        }
        if ($pageState.PageIndex -gt 0) {
            $params['NextLink'] = $pageState.PageUris[$pageState.PageIndex]
        }

        $apps = Show-InTUILoading -Title "[green]Loading apps...[/]" -ScriptBlock {
            Get-InTUIPagedResults @params
        }

        if ($null -eq $apps -or $apps.Results.Count -eq 0) {
            if (-not (Resolve-InTUIEmptyPageResult -State $pageState -EmptyMessage 'No apps found.')) {
                $exitList = $true
            }
            continue
        }

        $appChoices = @()
        foreach ($app in $apps.Results) {
            $appType = Get-InTUIAppTypeFriendlyName -ODataType $app.'@odata.type'
            $modified = Format-InTUIDate -DateString $app.lastModifiedDateTime
            $publisher = if ($app.publisher) { ConvertTo-InTUISafeMarkup -Text $app.publisher } else { 'Unknown' }

            $displayName = "[white]$(ConvertTo-InTUISafeMarkup -Text $app.displayName)[/] [grey]| $appType | $publisher | $modified[/]"
            $appChoices += $displayName
        }

        $choiceMap = Get-InTUIChoiceMap -Choices $appChoices
        $menuChoices = Get-InTUIPagedMenuChoices -Choices $choiceMap.Choices -HasPrevious:($pageState.PageIndex -gt 0) -HasNext:([bool]$apps.NextLink)

        Show-InTUIStatusBar -Total $apps.TotalCount -Showing $apps.Results.Count -HasMore:([bool]$apps.NextLink) -Page ($pageState.PageIndex + 1)

        $selection = Show-InTUIMenu -Title "[green]Select an app[/]" -Choices $menuChoices

        if ($selection -eq 'Back') {
            $exitList = $true
        }
        elseif (Update-InTUIPaginationState -State $pageState -Selection $selection -NextLink $apps.NextLink) {
            continue
        }
        elseif ($selection -ne '─────────────') {
            $idx = $choiceMap.IndexMap[$selection]
            if ($null -ne $idx -and $idx -lt $apps.Results.Count) {
                Show-InTUIAppDetail -AppId $apps.Results[$idx].id
            }
        }
    }
}

function Get-InTUIAppTypeFriendlyName {
    <#
    .SYNOPSIS
        Converts OData type to friendly app type name.
    #>
    param([string]$ODataType)

    switch -Wildcard ($ODataType) {
        '*win32LobApp'            { return 'Win32' }
        '*winGetApp'              { return 'WinGet' }
        '*windowsMobileMSI'       { return 'MSI' }
        '*windowsUniversalAppX'   { return 'APPX/MSIX' }
        '*windowsMicrosoftEdgeApp' { return 'Edge' }
        '*windowsStoreApp'        { return 'Store (Win)' }
        '*officeSuiteApp'         { return 'M365 Apps' }
        '*iosVppApp'              { return 'iOS VPP' }
        '*managedIOSStoreApp'     { return 'iOS Managed' }
        '*iosStoreApp'            { return 'iOS Store' }
        '*iosLobApp'              { return 'iOS LOB' }
        '*macOSLobApp'            { return 'macOS LOB' }
        '*macOSDmgApp'            { return 'macOS DMG' }
        '*macOSPkgApp'            { return 'macOS PKG' }
        '*macOSMicrosoftEdgeApp'  { return 'macOS Edge' }
        '*managedAndroidStoreApp' { return 'Android Managed' }
        '*androidManagedStoreApp' { return 'Managed Google Play' }
        '*androidStoreApp'        { return 'Android Store' }
        '*androidLobApp'          { return 'Android LOB' }
        '*webApp'                 { return 'Web App' }
        '*microsoftStoreForBusinessApp' { return 'Store for Business' }
        default                   { return ($ODataType -replace '#microsoft\.graph\.', '') }
    }
}

function ConvertTo-InTUIAppInstallState {
    <#
    .SYNOPSIS
        Normalizes Intune report install state strings/codes to camelCase values expected by InTUI views.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [AllowNull()]
        [object]$State
    )

    if ($null -eq $State) { return 'unknown' }
    $text = ([string]$State).Trim()
    if ([string]::IsNullOrWhiteSpace($text)) { return 'unknown' }

    switch -Regex ($text) {
        '^(installed|1|s1)$'                  { return 'installed' }
        '^(failed|2|installfailed|s2)$'       { return 'failed' }
        '^(notinstalled|3|s3)$'               { return 'notInstalled' }
        '^(uninstallfailed|4|s4)$'            { return 'uninstallFailed' }
        '^(pendinginstall|installpending|pending|5|s5)$' { return 'pending' }
        '^(notapplicable|6|s6)$'              { return 'notApplicable' }
        '^(available|7|s7)$'                  { return 'available' }
        default {
            if ($text.Length -eq 1) { return $text.ToLowerInvariant() }
            return ($text.Substring(0, 1).ToLowerInvariant() + $text.Substring(1))
        }
    }
}

function Format-InTUIMinimumOperatingSystem {
    <#
    .SYNOPSIS
        Formats a Graph minimumSupportedOperatingSystem object or string for display.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [AllowNull()]
        [object]$MinimumOS
    )

    if ($null -eq $MinimumOS) {
        return 'N/A'
    }

    if ($MinimumOS -is [string]) {
        if ([string]::IsNullOrWhiteSpace($MinimumOS)) { return 'N/A' }
        return $MinimumOS
    }

    $enabledVersions = [System.Collections.Generic.List[string]]::new()
    $entries = if ($MinimumOS -is [System.Collections.IDictionary]) {
        $MinimumOS.GetEnumerator()
    }
    else {
        $MinimumOS.PSObject.Properties
    }

    foreach ($entry in $entries) {
        $propName = if ($MinimumOS -is [System.Collections.IDictionary]) { [string]$entry.Key } else { [string]$entry.Name }
        if ($propName -eq '@odata.type') { continue }
        if ($entry.Value -eq $true) {
            $label = $propName -replace '^v', '' -replace '_', ' '
            $enabledVersions.Add($label)
        }
    }

    if ($enabledVersions.Count -gt 0) {
        return ($enabledVersions -join ', ')
    }

    return 'N/A'
}

function Get-InTUIAppDeviceInstallStatus {
    <#
    .SYNOPSIS
        Gets device-level app install status via Intune report action, falling back to per-device intent state if unavailable.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$AppId,

        [Parameter()]
        [string]$AppName
    )

    $reportSelect = @(
        'DeviceName'
        'UserPrincipalName'
        'Platform'
        'AppVersion'
        'InstallState'
        'AppInstallState'
        'LastModifiedDateTime'
        'DeviceId'
        'ErrorCode'
        'HexErrorCode'
    )

    $safeAppId = ConvertTo-InTUISafeFilterValue -Value $AppId
    $reportRows = [System.Collections.Generic.List[object]]::new()
    $reportComplete = $false
    $skip = 0
    $pageSize = 50
    $maxPages = 20

    for ($page = 0; $page -lt $maxPages; $page++) {
        $reportBody = @{
            filter  = "(ApplicationId eq '$safeAppId')"
            select  = $reportSelect
            skip    = $skip
            top     = $pageSize
            orderBy = @()
        }

        $response = Invoke-InTUIGraphRequest -Uri '/deviceManagement/reports/retrieveDeviceAppInstallationStatusReport' -Method POST -Body $reportBody -Beta -SuppressErrorOutput
        if ($null -eq $response -or $response -is [bool]) {
            $reportComplete = $false
            break
        }

        $converted = @(ConvertFrom-InTUIReportResponse -Response $response -DefaultFields $reportSelect)
        foreach ($row in $converted) {
            # Prefer non-localized canonical fields (AppInstallState / InstallState) over localized display strings
            $rawState = if (-not [string]::IsNullOrWhiteSpace([string]$row.AppInstallState)) {
                $row.AppInstallState
            }
            elseif ($null -ne $row.InstallState -and -not [string]::IsNullOrWhiteSpace([string]$row.InstallState)) {
                $row.InstallState
            }
            else {
                $row.PSObject.Properties['AppInstallState_loc']?.Value
            }

            $errorVal = if ($null -ne $row.ErrorCode -and [string]$row.ErrorCode -ne '0' -and -not [string]::IsNullOrWhiteSpace([string]$row.ErrorCode)) {
                $row.ErrorCode
            }
            elseif (-not [string]::IsNullOrWhiteSpace([string]$row.HexErrorCode) -and [string]$row.HexErrorCode -ne '0x00000000') {
                $row.HexErrorCode
            }
            else {
                $null
            }

            $reportRows.Add([pscustomobject]@{
                deviceName        = $row.DeviceName
                installState      = ConvertTo-InTUIAppInstallState -State $rawState
                userPrincipalName = $row.UserPrincipalName
                osVersion         = $row.Platform
                lastSyncDateTime  = $row.LastModifiedDateTime
                displayVersion    = $row.AppVersion
                mobileAppIntent   = $null
                errorCode         = $errorVal
            })
        }

        $totalRows = $response.PSObject.Properties['TotalRowCount']?.Value
        if ($converted.Count -lt $pageSize -or ($null -ne $totalRows -and $reportRows.Count -ge [int]$totalRows) -or ($page -eq ($maxPages - 1))) {
            $reportComplete = $true
            break
        }
        $skip += $pageSize
    }

    if ($reportComplete) {
        return @($reportRows)
    }

    # Fallback when the reporting endpoint is unavailable or a later report page fails
    $devices = Get-InTUIPagedResults -Uri '/deviceManagement/managedDevices' -Beta -PageSize 100 -Select 'id,deviceName,userId,userPrincipalName,osVersion,lastSyncDateTime'
    if ($null -eq $devices -or $devices.Results.Count -eq 0) {
        return @()
    }

    $statuses = foreach ($device in $devices.Results) {
        if ([string]::IsNullOrWhiteSpace($device.userId)) {
            continue
        }

        $intentState = Invoke-InTUIGraphRequest -Uri "/users('$($device.userId)')/mobileAppIntentAndStates('$($device.id)')" -Beta
        $mobileApps = Get-InTUIAppIntentMobileApp -Response $intentState
        $matchingApp = @($mobileApps | Where-Object {
                $_.applicationId -eq $AppId -or
                $_.id -eq $AppId -or
                (-not [string]::IsNullOrWhiteSpace($AppName) -and $_.displayName -eq $AppName)
            } | Select-Object -First 1)

        if ($matchingApp.Count -eq 0) {
            continue
        }

        [pscustomobject]@{
            deviceName        = $device.deviceName
            installState      = $matchingApp[0].installState
            userPrincipalName = $device.userPrincipalName
            osVersion         = $device.osVersion
            lastSyncDateTime  = $device.lastSyncDateTime
            displayVersion    = $matchingApp[0].displayVersion
            mobileAppIntent   = $matchingApp[0].mobileAppIntent
            errorCode         = $matchingApp[0].errorCode
        }
    }

    return @($statuses)
}

function Get-InTUIAppUserInstallStatus {
    <#
    .SYNOPSIS
        Gets user-level app install status using the Intune report action.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$AppId
    )

    $reportBody = @{
        filter  = "(ApplicationId eq '$(ConvertTo-InTUISafeFilterValue -Value $AppId)')"
        select  = @(
            'UserId'
            'ApplicationId'
            'UserName'
            'UserPrincipalName'
            'InstalledCount'
            'FailedCount'
            'PendingInstallCount'
            'NotApplicableCount'
            'NotInstalledCount'
        )
        skip    = 0
        top     = 100
        orderBy = @('UserName')
    }

    $response = Invoke-InTUIGraphRequest -Uri '/deviceManagement/reports/getUserInstallStatusReport' -Method POST -Body $reportBody -Beta
    return ConvertFrom-InTUIReportResponse -Response $response -DefaultFields $reportBody.select
}

function Show-InTUIAppDetail {
    <#
    .SYNOPSIS
        Displays detailed information about a specific app.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$AppId
    )

    $exitDetail = $false

    while (-not $exitDetail) {
        Clear-Host
        Show-InTUIHeader

        $app = Show-InTUILoading -Title "[green]Loading app details...[/]" -ScriptBlock {
            Invoke-InTUIGraphRequest -Uri "/deviceAppManagement/mobileApps/$AppId" -Beta
        }

        if ($null -eq $app) {
            Show-InTUIError "Failed to load app details."
            Read-InTUIKey
            return
        }

        Show-InTUIBreadcrumb -Path @('Home', 'Apps', $app.displayName)

        Add-InTUIHistoryEntry -ViewType 'App' -ViewId $AppId -DisplayName $app.displayName

        $appType = Get-InTUIAppTypeFriendlyName -ODataType $app.'@odata.type'
        $safeDescription = if ($app.description) {
            ConvertTo-InTUISafeMarkup -Text $app.description.Substring(0, [Math]::Min(200, $app.description.Length))
        }
        else { 'N/A' }

        $propsContent = @"
[bold white]$(ConvertTo-InTUISafeMarkup -Text $app.displayName)[/]

[grey]Type:[/]              $appType
[grey]Publisher:[/]         $(ConvertTo-InTUISafeMarkup -Text ($app.publisher ?? 'N/A'))
[grey]Description:[/]       $safeDescription
[grey]Created:[/]           $(Format-InTUIDate -DateString $app.createdDateTime)
[grey]Last Modified:[/]     $(Format-InTUIDate -DateString $app.lastModifiedDateTime)
[grey]Is Featured:[/]       $($app.isFeatured ?? $false)
[grey]Privacy URL:[/]       $(ConvertTo-InTUISafeMarkup -Text ($app.privacyInformationUrl ?? 'N/A'))
[grey]Info URL:[/]          $(ConvertTo-InTUISafeMarkup -Text ($app.informationUrl ?? 'N/A'))
[grey]Owner:[/]             $(ConvertTo-InTUISafeMarkup -Text ($app.owner ?? 'N/A'))
[grey]Developer:[/]         $(ConvertTo-InTUISafeMarkup -Text ($app.developer ?? 'N/A'))
[grey]Notes:[/]             $(ConvertTo-InTUISafeMarkup -Text ($app.notes ?? 'N/A'))
"@

        Show-InTUIPanel -Title "[green]App Properties[/]" -Content $propsContent -BorderColor Green

        if ($app.'@odata.type' -match 'win32LobApp') {
            $minOsDisplay = Format-InTUIMinimumOperatingSystem -MinimumOS $app.minimumSupportedOperatingSystem
            $win32Content = @"
[grey]File Name:[/]         $(ConvertTo-InTUISafeMarkup -Text ($app.fileName ?? 'N/A'))
[grey]Install Command:[/]   $(ConvertTo-InTUISafeMarkup -Text ($app.installCommandLine ?? 'N/A'))
[grey]Uninstall Command:[/] $(ConvertTo-InTUISafeMarkup -Text ($app.uninstallCommandLine ?? 'N/A'))
[grey]Setup File Path:[/]   $(ConvertTo-InTUISafeMarkup -Text ($app.setupFilePath ?? 'N/A'))
[grey]Min OS Version:[/]    $(ConvertTo-InTUISafeMarkup -Text $minOsDisplay)
"@
            Show-InTUIPanel -Title "[cyan]Win32 App Details[/]" -Content $win32Content -BorderColor Cyan1
        }

        $actionChoices = @(
            'View Assignments',
            'Create Assignment',
            'View Device Install Status',
            'View User Install Status'
        )
        if ($app.'@odata.type' -match 'win32') {
            $actionChoices += 'View Dependencies & Supersedence'
        }
        $actionChoices += '─────────────', 'Back to Apps'

        $action = Show-InTUIMenu -Title "[green]App Actions[/]" -Choices $actionChoices

        Write-InTUILog -Message "App detail action" -Context @{ AppId = $AppId; AppName = $app.displayName; Action = $action }

        switch ($action) {
            'View Assignments' {
                Show-InTUIAppAssignments -AppId $AppId -AppName $app.displayName
            }
            'Create Assignment' {
                New-InTUIAppAssignment -AppId $AppId -AppName $app.displayName
            }
            'View Device Install Status' {
                Show-InTUIAppDeviceStatus -AppId $AppId -AppName $app.displayName
            }
            'View User Install Status' {
                Show-InTUIAppUserStatus -AppId $AppId -AppName $app.displayName
            }
            'View Dependencies & Supersedence' {
                Show-InTUIWin32AppDependencies -AppId $AppId -AppName $app.displayName
            }
            'Back to Apps' {
                $exitDetail = $true
            }
            default {
                continue
            }
        }
    }
}

function Select-InTUIGroup {
    <#
    .SYNOPSIS
        Displays a group picker and returns the selected group.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [string]$Title = "Select a group"
    )

    $searchTerm = Read-InTUITextInput -Message "[green]Group name starts with[/] [grey](press Enter to list the first 50)[/]"
    $groupParams = @{ Uri = '/groups'; PageSize = 50; Select = 'id,displayName,description' }
    if (-not [string]::IsNullOrWhiteSpace($searchTerm)) {
        $groupParams['Filter'] = "startswith(displayName,'$(ConvertTo-InTUISafeFilterValue -Value $searchTerm.Trim())')"
    }

    $groups = Show-InTUILoading -Title "[green]Loading groups...[/]" -ScriptBlock {
        Get-InTUIPagedResults @groupParams
    }

    if ($null -eq $groups -or $groups.Results.Count -eq 0) {
        Show-InTUIWarning "No groups found."
        Read-InTUIKey
        return $null
    }

    if ($groups.NextLink) {
        Show-InTUIInfo "Only the first $($groups.Results.Count) matching groups are listed."
    }

    $groupChoices = @()
    foreach ($group in $groups.Results) {
        $desc = if ($group.description) { $group.description.Substring(0, [Math]::Min(50, $group.description.Length)) } else { 'No description' }
        $groupChoices += "[white]$(ConvertTo-InTUISafeMarkup -Text $group.displayName)[/] [grey]| $desc[/]"
    }

    $choiceMap = Get-InTUIChoiceMap -Choices $groupChoices
    $menuChoices = @($choiceMap.Choices + '─────────────' + 'Cancel')

    $selection = Show-InTUIMenu -Title "[green]$Title[/]" -Choices $menuChoices

    if ($selection -eq 'Cancel' -or $selection -eq '─────────────') {
        return $null
    }

    $idx = $choiceMap.IndexMap[$selection]
    if ($null -ne $idx -and $idx -lt $groups.Results.Count) {
        return $groups.Results[$idx]
    }

    return $null
}

function Get-InTUIObjectPropertyValue {
    <#
    .SYNOPSIS
        Reads a property from a hashtable or PSObject.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [AllowNull()]
        [object]$InputObject,

        [Parameter(Mandatory)]
        [string]$PropertyName
    )

    if ($null -eq $InputObject) {
        return $null
    }

    if ($InputObject -is [System.Collections.IDictionary]) {
        if ($InputObject.Contains($PropertyName)) {
            return $InputObject[$PropertyName]
        }
        return $null
    }

    $property = $InputObject.PSObject.Properties[$PropertyName]
    if ($property) {
        return $property.Value
    }

    return $null
}

function Get-InTUIAssignmentTargetSignature {
    <#
    .SYNOPSIS
        Creates a stable comparison key for mobile app assignment targets.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [AllowNull()]
        [object]$Target
    )

    $targetType = Get-InTUIObjectPropertyValue -InputObject $Target -PropertyName '@odata.type'
    $groupId = Get-InTUIObjectPropertyValue -InputObject $Target -PropertyName 'groupId'
    $filterId = Get-InTUIObjectPropertyValue -InputObject $Target -PropertyName 'deviceAndAppManagementAssignmentFilterId'
    $filterType = Get-InTUIObjectPropertyValue -InputObject $Target -PropertyName 'deviceAndAppManagementAssignmentFilterType'

    return @($targetType, $groupId, $filterId, $filterType) -join '|'
}

function ConvertTo-InTUIMobileAppAssignmentRequest {
    <#
    .SYNOPSIS
        Converts a Graph mobileAppAssignment response into an assign action request item.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$Assignment
    )

    return [ordered]@{
        '@odata.type' = '#microsoft.graph.mobileAppAssignment'
        intent        = Get-InTUIObjectPropertyValue -InputObject $Assignment -PropertyName 'intent'
        target        = Get-InTUIObjectPropertyValue -InputObject $Assignment -PropertyName 'target'
        settings      = Get-InTUIObjectPropertyValue -InputObject $Assignment -PropertyName 'settings'
    }
}

function New-InTUIMobileAppAssignmentRequestBody {
    <#
    .SYNOPSIS
        Builds an append-safe mobile app assign action body.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$AppId,

        [Parameter(Mandatory)]
        [hashtable]$Assignment
    )

    # The assign action replaces the whole set, so an assignment missing here would be deleted.
    # Read every page, live, and give up if any page fails.
    $existingAssignments = @()
    $nextUri = "/deviceAppManagement/mobileApps/$AppId/assignments"
    while ($nextUri) {
        $existingAssignmentsResponse = Invoke-InTUIGraphRequest -Uri $nextUri -Beta -NoCache
        if ($null -eq $existingAssignmentsResponse) {
            return $null
        }

        if ($existingAssignmentsResponse.value) {
            $existingAssignments += @($existingAssignmentsResponse.value)
        }
        elseif ($existingAssignmentsResponse -is [array]) {
            $existingAssignments += @($existingAssignmentsResponse)
        }
        $nextUri = $existingAssignmentsResponse.'@odata.nextLink'
    }

    $newTargetSignature = Get-InTUIAssignmentTargetSignature -Target $Assignment.target
    $newIntent = Get-InTUIObjectPropertyValue -InputObject $Assignment -PropertyName 'intent'

    $mobileAppAssignments = @()
    foreach ($existingAssignment in $existingAssignments) {
        $existingTargetSignature = Get-InTUIAssignmentTargetSignature -Target (Get-InTUIObjectPropertyValue -InputObject $existingAssignment -PropertyName 'target')
        $existingIntent = Get-InTUIObjectPropertyValue -InputObject $existingAssignment -PropertyName 'intent'

        if ($existingTargetSignature -eq $newTargetSignature -and $existingIntent -eq $newIntent) {
            continue
        }

        $mobileAppAssignments += ConvertTo-InTUIMobileAppAssignmentRequest -Assignment $existingAssignment
    }

    $mobileAppAssignments += ConvertTo-InTUIMobileAppAssignmentRequest -Assignment $Assignment

    return @{
        mobileAppAssignments = @($mobileAppAssignments)
    }
}

function New-InTUIAppAssignment {
    <#
    .SYNOPSIS
        Creates a new app assignment.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$AppId,

        [Parameter()]
        [string]$AppName
    )

    Clear-Host
    Show-InTUIHeader
    Show-InTUIBreadcrumb -Path @('Home', 'Apps', $AppName, 'Create Assignment')

    # Select intent
    $intentChoices = @(
        'Required (auto-install)',
        'Available (user choice)',
        'Uninstall',
        '─────────────',
        'Cancel'
    )

    $intentSelection = Show-InTUIMenu -Title "[green]Select Assignment Intent[/]" -Choices $intentChoices

    if ($intentSelection -eq 'Cancel' -or $intentSelection -eq '─────────────') {
        return
    }

    $intent = switch ($intentSelection) {
        'Required (auto-install)' { 'required' }
        'Available (user choice)' { 'available' }
        'Uninstall'               { 'uninstall' }
    }

    # Select target type
    $targetChoices = @(
        'All Users',
        'All Devices',
        'Select Group',
        '─────────────',
        'Cancel'
    )

    $targetSelection = Show-InTUIMenu -Title "[green]Select Target[/]" -Choices $targetChoices

    if ($targetSelection -eq 'Cancel' -or $targetSelection -eq '─────────────') {
        return
    }

    $group = $null
    $target = $null
    $targetDisplay = $null

    switch ($targetSelection) {
        'All Users' {
            $target = @{ '@odata.type' = '#microsoft.graph.allLicensedUsersAssignmentTarget' }
            $targetDisplay = 'All Users'
        }
        'All Devices' {
            $target = @{ '@odata.type' = '#microsoft.graph.allDevicesAssignmentTarget' }
            $targetDisplay = 'All Devices'
        }
        'Select Group' {
            $group = Select-InTUIGroup -Title "Select target group"
            if (-not $group) { return }
            $target = @{
                '@odata.type' = '#microsoft.graph.groupAssignmentTarget'
                groupId = $group.id
            }
            $targetDisplay = "Group: $(ConvertTo-InTUISafeMarkup -Text $group.displayName)"
        }
    }

    $confirm = Show-InTUIConfirm -Message "[yellow]Create $intent assignment for $AppName to $targetDisplay?[/]"

    if (-not $confirm) {
        return
    }

    $assignment = @{
        '@odata.type' = '#microsoft.graph.mobileAppAssignment'
        intent        = $intent
        target        = $target
        settings      = $null
    }

    Write-InTUILog -Message "Creating app assignment" -Context @{
        AppId = $AppId
        AppName = $AppName
        Intent = $intent
        Target = $targetDisplay
    }

    $result = Show-InTUILoading -Title "[green]Creating assignment...[/]" -ScriptBlock {
        $body = New-InTUIMobileAppAssignmentRequestBody -AppId $AppId -Assignment $assignment
        if ($null -eq $body) {
            return $null
        }
        Invoke-InTUIGraphRequest -Uri "/deviceAppManagement/mobileApps/$AppId/assign" -Method POST -Body $body -Beta
    }

    if ($null -ne $result) {
        Show-InTUISuccess "Assignment created successfully."
    }
    else {
        Show-InTUIError "Failed to create assignment."
    }

    Read-InTUIKey
}

function Show-InTUIAppAssignments {
    <#
    .SYNOPSIS
        Displays app assignments.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$AppId,

        [Parameter()]
        [string]$AppName
    )

    Clear-Host
    Show-InTUIHeader
    Show-InTUIBreadcrumb -Path @('Home', 'Apps', $AppName, 'Assignments')

    $assignments = Show-InTUILoading -Title "[green]Loading assignments...[/]" -ScriptBlock {
        Invoke-InTUIGraphRequest -Uri "/deviceAppManagement/mobileApps/$AppId/assignments" -Beta
    }

    if (-not $assignments.value) {
        Show-InTUIWarning "No assignments found for this app."
        Read-InTUIKey
        return
    }

    $rows = @()
    $groupAssignments = @()
    foreach ($assignment in $assignments.value) {
        $intent = switch ($assignment.intent) {
            'required'         { '[green]Required[/]' }
            'available'        { '[blue]Available[/]' }
            'uninstall'        { '[red]Uninstall[/]' }
            'availableWithoutEnrollment' { '[yellow]Available (No Enrollment)[/]' }
            default            { $assignment.intent }
        }

        $targetType = switch ($assignment.target.'@odata.type') {
            '#microsoft.graph.allLicensedUsersAssignmentTarget' { 'All Users' }
            '#microsoft.graph.allDevicesAssignmentTarget'       { 'All Devices' }
            '#microsoft.graph.groupAssignmentTarget'            { "Group: $($assignment.target.groupId)" }
            '#microsoft.graph.exclusionGroupAssignmentTarget'   { "[red]Exclude:[/] $($assignment.target.groupId)" }
            default { $assignment.target.'@odata.type' -replace '#microsoft\.graph\.', '' }
        }

        $rows += , @($intent, $targetType)

        # Track group assignments for cross-reference
        if ($assignment.target.groupId) {
            $groupAssignments += $assignment.target.groupId
        }
    }

    Render-InTUITable -Title "App Assignments" -Columns @('Intent', 'Target') -Rows $rows

    if ($groupAssignments.Count -gt 0) {
        $groupChoices = @()
        foreach ($gId in ($groupAssignments | Sort-Object -Unique)) {
            $groupChoices += $gId
        }
        $groupChoices += 'Back'

        $selection = Show-InTUIMenu -Title "[green]View group detail[/]" -Choices $groupChoices
        if ($selection -ne 'Back') {
            Show-InTUIGroupDetail -GroupId $selection
        }
    }
    else {
        Read-InTUIKey
    }
}

function Show-InTUIAppDeviceStatus {
    <#
    .SYNOPSIS
        Shows app device install statuses.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$AppId,

        [Parameter()]
        [string]$AppName
    )

    Clear-Host
    Show-InTUIHeader
    Show-InTUIBreadcrumb -Path @('Home', 'Apps', $AppName, 'Device Install Status')

    $statuses = Show-InTUILoading -Title "[green]Loading device install status...[/]" -ScriptBlock {
        Get-InTUIAppDeviceInstallStatus -AppId $AppId -AppName $AppName
    }

    if (-not $statuses) {
        Show-InTUIWarning "No device install status data available."
        Read-InTUIKey
        return
    }

    $rows = @()
    foreach ($status in $statuses) {
        $installColor = Get-InTUIInstallStateColor -State $status.installState

        $rows += , @(
            ($status.deviceName ?? 'N/A'),
            "[$installColor]$($status.installState)[/]",
            ($status.userPrincipalName ?? 'N/A'),
            ($status.osVersion ?? 'N/A'),
            (Format-InTUIDate -DateString $status.lastSyncDateTime)
        )
    }

    Show-InTUITable -Title "Device Install Status" -Columns @('Device', 'Status', 'User', 'OS Version', 'Last Sync') -Rows $rows
    Read-InTUIKey
}

function Show-InTUIAppUserStatus {
    <#
    .SYNOPSIS
        Shows app user install statuses.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$AppId,

        [Parameter()]
        [string]$AppName
    )

    Clear-Host
    Show-InTUIHeader
    Show-InTUIBreadcrumb -Path @('Home', 'Apps', $AppName, 'User Install Status')

    $statuses = Show-InTUILoading -Title "[green]Loading user install status...[/]" -ScriptBlock {
        Get-InTUIAppUserInstallStatus -AppId $AppId
    }

    if (-not $statuses) {
        Show-InTUIWarning "No user install status data available."
        Read-InTUIKey
        return
    }

    $rows = @()
    foreach ($status in $statuses) {
        $rows += , @(
            ($status.UserPrincipalName ?? $status.UserName ?? 'N/A'),
            ($status.InstalledCount ?? 0),
            ($status.FailedCount ?? 0),
            ($status.NotInstalledCount ?? 0)
        )
    }

    Show-InTUITable -Title "User Install Status" -Columns @('User', 'Installed', 'Failed', 'Not Installed') -Rows $rows
    Read-InTUIKey
}

function Show-InTUIAppInstallStatusMonitor {
    <#
    .SYNOPSIS
        Shows overview of app install status across all apps.
    #>
    [CmdletBinding()]
    param()

    Clear-Host
    Show-InTUIHeader
    Show-InTUIBreadcrumb -Path @('Home', 'Apps', 'Install Status Monitor')

    $apps = Show-InTUILoading -Title "[green]Loading app status overview...[/]" -ScriptBlock {
        Get-InTUIPagedResults -Uri '/deviceAppManagement/mobileApps' -Beta -PageSize 25 -Select 'id,displayName'
    }

    if ($null -eq $apps -or $apps.Results.Count -eq 0) {
        Show-InTUIWarning "No apps found."
        Read-InTUIKey
        return
    }

    Write-InTUIText "[bold]App Install Status Summary[/]"
    Write-InTUIText "[grey]Select an app to view detailed install status[/]"
    Write-Host ""

    $choices = @()
    foreach ($app in $apps.Results) {
        $appType = Get-InTUIAppTypeFriendlyName -ODataType $app.'@odata.type'
        $choices += "$(ConvertTo-InTUISafeMarkup -Text $app.displayName) [grey]($appType)[/]"
    }
    $choiceMap = Get-InTUIChoiceMap -Choices $choices
    $menuChoices = @($choiceMap.Choices + '─────────────' + 'Back')

    $selection = Show-InTUIMenu -Title "[green]Select app for status[/]" -Choices $menuChoices

    if ($selection -eq 'Back' -or $selection -eq '─────────────') {
        return
    }

    $idx = $choiceMap.IndexMap[$selection]
    if ($null -ne $idx -and $idx -lt $apps.Results.Count) {
        Show-InTUIAppDeviceStatus -AppId $apps.Results[$idx].id -AppName $apps.Results[$idx].displayName
    }
}

function Invoke-InTUIBulkAppAssignment {
    <#
    .SYNOPSIS
        Assigns multiple apps to a group in bulk.
    #>
    [CmdletBinding()]
    param()

    Clear-Host
    Show-InTUIHeader
    Show-InTUIBreadcrumb -Path @('Home', 'Apps', 'Bulk Assign Apps')

    # Load apps
    $apps = Show-InTUILoading -Title "[green]Loading apps...[/]" -ScriptBlock {
        Get-InTUIPagedResults -Uri '/deviceAppManagement/mobileApps' -Beta -PageSize 50 -Select 'id,displayName'
    }

    if ($null -eq $apps -or $apps.Results.Count -eq 0) {
        Show-InTUIWarning "No apps found."
        Read-InTUIKey
        return
    }

    Write-InTUIText "[bold]Bulk App Assignment[/]"
    Write-InTUIText "[grey]Select multiple apps to assign to a group[/]"
    Write-Host ""

    # Multi-select apps
    $appChoices = @()
    foreach ($app in $apps.Results) {
        $appType = Get-InTUIAppTypeFriendlyName -ODataType $app.'@odata.type'
        $appChoices += "$(ConvertTo-InTUISafeMarkup -Text $app.displayName) [grey]($appType)[/]"
    }

    $choiceMap = Get-InTUIChoiceMap -Choices $appChoices
    $selectedApps = @(Show-InTUIMultiSelect -Title "[green]Select apps (Space to select, Enter to confirm)[/]" -Choices $choiceMap.Choices -PageSize 15)

    if (-not $selectedApps -or $selectedApps.Count -eq 0) {
        Show-InTUIWarning "No apps selected."
        Read-InTUIKey
        return
    }

    # Map selections back to app objects
    $selectedAppObjects = @()
    foreach ($selection in $selectedApps) {
        $idx = $choiceMap.IndexMap[$selection]
        if ($null -ne $idx) {
            $selectedAppObjects += $apps.Results[$idx]
        }
    }

    Write-Host ""
    Write-InTUIText "[white]Selected $($selectedAppObjects.Count) app(s)[/]"

    # Select intent
    $intentChoices = @(
        'Required (auto-install)',
        'Available (user choice)',
        'Uninstall',
        '─────────────',
        'Cancel'
    )

    $intentSelection = Show-InTUIMenu -Title "[green]Select Assignment Intent[/]" -Choices $intentChoices

    if ($intentSelection -eq 'Cancel' -or $intentSelection -eq '─────────────') {
        return
    }

    $intent = switch ($intentSelection) {
        'Required (auto-install)' { 'required' }
        'Available (user choice)' { 'available' }
        'Uninstall'               { 'uninstall' }
    }

    # Select target
    $targetChoices = @(
        'All Users',
        'All Devices',
        'Select Group',
        '─────────────',
        'Cancel'
    )

    $targetSelection = Show-InTUIMenu -Title "[green]Select Target[/]" -Choices $targetChoices

    if ($targetSelection -eq 'Cancel' -or $targetSelection -eq '─────────────') {
        return
    }

    $group = $null
    $target = $null
    $targetDisplay = $null

    switch ($targetSelection) {
        'All Users' {
            $target = @{ '@odata.type' = '#microsoft.graph.allLicensedUsersAssignmentTarget' }
            $targetDisplay = 'All Users'
        }
        'All Devices' {
            $target = @{ '@odata.type' = '#microsoft.graph.allDevicesAssignmentTarget' }
            $targetDisplay = 'All Devices'
        }
        'Select Group' {
            $group = Select-InTUIGroup -Title "Select target group"
            if (-not $group) { return }
            $target = @{
                '@odata.type' = '#microsoft.graph.groupAssignmentTarget'
                groupId = $group.id
            }
            $targetDisplay = "Group: $(ConvertTo-InTUISafeMarkup -Text $group.displayName)"
        }
    }

    # Confirm
    $appNames = ($selectedAppObjects | ForEach-Object { $_.displayName }) -join ", "
    if ($appNames.Length -gt 100) {
        $appNames = $appNames.Substring(0, 100) + "..."
    }

    $confirm = Show-InTUIConfirm -Message "[yellow]Create $intent assignments for $($selectedAppObjects.Count) apps to $targetDisplay?[/]"

    if (-not $confirm) {
        return
    }

    # Execute bulk assignment
    Write-InTUILog -Message "Starting bulk app assignment" -Context @{
        AppCount = $selectedAppObjects.Count
        Intent = $intent
        Target = $targetDisplay
    }

    $successCount = 0
    $failCount = 0

    $assignment = @{
        '@odata.type' = '#microsoft.graph.mobileAppAssignment'
        intent        = $intent
        target        = $target
        settings      = $null
    }

    foreach ($app in $selectedAppObjects) {
        $body = New-InTUIMobileAppAssignmentRequestBody -AppId $app.id -Assignment $assignment
        if ($null -eq $body) {
            $failCount++
            Write-InTUILog -Level 'WARN' -Message "Failed to load existing app assignments" -Context @{ AppName = $app.displayName }
            continue
        }

        $result = Invoke-InTUIGraphRequest -Uri "/deviceAppManagement/mobileApps/$($app.id)/assign" -Method POST -Body $body -Beta

        if ($null -ne $result) {
            $successCount++
        }
        else {
            $failCount++
            Write-InTUILog -Level 'WARN' -Message "Failed to assign app" -Context @{ AppName = $app.displayName }
        }
    }

    Write-InTUILog -Message "Bulk assignment completed" -Context @{
        Success = $successCount
        Failed = $failCount
    }

    if ($failCount -eq 0) {
        Show-InTUISuccess "Successfully assigned $successCount app(s) to $targetDisplay."
    }
    else {
        Show-InTUIWarning "Assigned $successCount app(s), $failCount failed."
    }

    Read-InTUIKey
}
