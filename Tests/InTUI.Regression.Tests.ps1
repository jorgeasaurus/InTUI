#Requires -Modules Pester

<#
.SYNOPSIS
    Regression tests for bugs fixed in 1.1.0.
#>

BeforeAll {
    . "$PSScriptRoot/TestBootstrap.ps1"
    . $InTUITestBootstrap
    . "$ProjectRoot/Public/Export-InTUIData.ps1"
    . "$ProjectRoot/Public/Connect-InTUI.ps1"
    . "$ProjectRoot/Public/Start-InTUI.ps1"

    $script:Connected = $true
    $script:LogFilePath = $null

    function Get-PlainText {
        param([string]$Text)
        return $Text -replace "`e\[[0-9;]*m", ''
    }

    function New-GroupAssignment {
        param([string]$GroupId, [string]$Type = 'groupAssignmentTarget')
        [pscustomobject]@{ target = [pscustomobject]@{ '@odata.type' = "#microsoft.graph.$Type"; groupId = $GroupId } }
    }

    function New-AssignmentEntry {
        param([string]$GroupId)
        @{ intent = 'required'; target = @{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = $GroupId } }
    }

    function New-Policy {
        param([string]$Name, [object[]]$Assignments)
        [pscustomobject]@{ Id = $Name; Name = $Name; Type = 'Compliance'; Platform = 'Windows'; Assignments = $Assignments }
    }
}

Describe 'Response cache' {
    BeforeEach {
        $script:CacheEnabled = $true
        $script:CacheTTL = 300
        $script:CachePath = Join-Path $TestDrive ([guid]::NewGuid())
        $script:TenantId = 'tenant-a'
        $script:Account = 'admin@a.example'
    }

    AfterAll {
        $script:CacheEnabled = $false
    }

    It 'Should never write BitLocker recovery keys to disk' {
        Mock Invoke-MgGraphRequest { [pscustomobject]@{ key = '111111-222222' } }

        $result = Invoke-InTUIGraphRequest -Uri '/informationProtection/bitlocker/recoveryKeys/1?$select=key'

        $result.key | Should -Be '111111-222222'
        @(Get-ChildItem $script:CachePath -ErrorAction SilentlyContinue).Count | Should -Be 0
    }

    It 'Should delete recovery keys cached by earlier versions and keep other fresh entries' {
        $null = New-Item $script:CachePath -ItemType Directory
        $now = [DateTime]::UtcNow.ToString('o')
        @{ Uri = 'https://graph.microsoft.com/v1.0/informationProtection/bitlocker/recoveryKeys/1'; Timestamp = $now; Data = @{ key = 'x' } } |
            ConvertTo-Json | Set-Content (Join-Path $script:CachePath 'key.json')
        @{ Uri = 'https://graph.microsoft.com/v1.0/users'; Timestamp = $now; Data = @{} } |
            ConvertTo-Json | Set-Content (Join-Path $script:CachePath 'users.json')

        $null = Clear-InTUICache -ExpiredOnly

        (Get-ChildItem $script:CachePath).Name | Should -Be 'users.json'
    }

    It 'Should not serve one tenant or account data cached for another' {
        Mock Invoke-MgGraphRequest { [pscustomobject]@{ id = "$script:TenantId/$script:Account" } }

        $null = Invoke-InTUIGraphRequest -Uri '/users/1'
        $script:TenantId = 'tenant-b'
        (Invoke-InTUIGraphRequest -Uri '/users/1').id | Should -Be 'tenant-b/admin@a.example'
        $script:Account = 'other@b.example'
        (Invoke-InTUIGraphRequest -Uri '/users/1').id | Should -Be 'tenant-b/other@b.example'
    }

    It 'Should not share data between apps that have the same display name' {
        Mock Invoke-MgGraphRequest { [pscustomobject]@{ id = $script:ConnectedClientId } }

        try {
            $script:ConnectedClientId = 'app-1'
            $null = Invoke-InTUIGraphRequest -Uri '/users/1'
            $script:ConnectedClientId = 'app-2'
            (Invoke-InTUIGraphRequest -Uri '/users/1').id | Should -Be 'app-2'
        }
        finally {
            $script:ConnectedClientId = $null
        }
    }

    It 'Should not return a first page when all pages are requested' {
        Mock Invoke-MgGraphRequest {
            if ($Uri -match 'page2') { return [pscustomobject]@{ value = @([pscustomobject]@{ id = 2 }) } }
            [pscustomobject]@{ value = @([pscustomobject]@{ id = 1 }); '@odata.nextLink' = 'https://graph.microsoft.com/v1.0/users?page2' }
        }

        $null = Invoke-InTUIGraphRequest -Uri '/users'
        @(Invoke-InTUIGraphRequest -Uri '/users' -All).id | Should -Be @(1, 2)
    }

    It 'Should read fresh data after a write' {
        $script:Name = 'old'
        Mock Invoke-MgGraphRequest { if ($Method -eq 'GET') { [pscustomobject]@{ name = $script:Name } } }

        $null = Invoke-InTUIGraphRequest -Uri '/users/1'
        $script:Name = 'new'
        (Invoke-InTUIGraphRequest -Uri '/users/1').name | Should -Be 'old'
        $null = Invoke-InTUIGraphRequest -Uri '/users/1' -Method PATCH -Body @{ name = 'new' }
        (Invoke-InTUIGraphRequest -Uri '/users/1').name | Should -Be 'new'
    }
}

Describe 'App assignment request body' {
    BeforeEach {
        $script:CacheEnabled = $true
        $script:CacheTTL = 300
        $script:CachePath = Join-Path $TestDrive ([guid]::NewGuid())
    }

    AfterAll {
        $script:CacheEnabled = $false
    }

    It 'Should keep an assignment that was made after the first read' {
        $script:Stored = @()
        Mock Invoke-MgGraphRequest {
            if ($Method -eq 'POST') {
                $script:Stored = @(($Body | ConvertFrom-Json).mobileAppAssignments)
                return
            }
            [pscustomobject]@{ value = @($script:Stored) }
        }

        foreach ($group in 'g1', 'g2') {
            $body = New-InTUIMobileAppAssignmentRequestBody -AppId 'app' -Assignment (New-AssignmentEntry $group)
            $null = Invoke-InTUIGraphRequest -Uri '/deviceAppManagement/mobileApps/app/assign' -Method POST -Beta -Body $body
        }

        $script:Stored.target.groupId | Should -Be @('g1', 'g2')
    }

    It 'Should include assignments from every page' {
        Mock Invoke-MgGraphRequest {
            if ($Uri -match 'page2') { return [pscustomobject]@{ value = @(New-GroupAssignment 'g2') } }
            [pscustomobject]@{ value = @(New-GroupAssignment 'g1'); '@odata.nextLink' = 'https://graph.microsoft.com/beta/x?page2' }
        }

        $body = New-InTUIMobileAppAssignmentRequestBody -AppId 'app' -Assignment (New-AssignmentEntry 'g3')
        @($body.mobileAppAssignments).Count | Should -Be 3
    }

    It 'Should return nothing when a later page fails' {
        Mock Write-InTUIText { }
        Mock Invoke-MgGraphRequest {
            if ($Uri -match 'page2') { throw 'gateway timeout' }
            [pscustomobject]@{ value = @(New-GroupAssignment 'g1'); '@odata.nextLink' = 'https://graph.microsoft.com/beta/x?page2' }
        }

        New-InTUIMobileAppAssignmentRequestBody -AppId 'app' -Assignment (New-AssignmentEntry 'g3') | Should -BeNullOrEmpty
    }
}

Describe 'Escape in Show-InTUIMenu' {
    BeforeEach {
        $script:HasArrowKeySupport = $true
        Mock Show-InTUIMenuArrowSingle { 'BACK' }
    }

    It 'Should pick <Expected>' -ForEach @(
        @{ Choices = @('Required', 'Available', 'Cancel'); Expected = 'Cancel' }
        @{ Choices = @('Backup policy', 'Other', 'Back to Apps'); Expected = 'Back to Apps' }
    ) {
        Show-InTUIMenu -Title 'Pick' -Choices $Choices | Should -Be $Expected
    }
}

Describe 'Dates' {
    It 'Should treat <Name> as UTC in every culture' -ForEach @(
        @{ Name = 'a DateTime object'; Convert = { param($d) $d } }
        @{ Name = 'an unspecified DateTime'; Convert = { param($d) [DateTime]::SpecifyKind($d, 'Unspecified') } }
        @{ Name = 'a local DateTime'; Convert = { param($d) $d.ToLocalTime() } }
        @{ Name = 'an ISO string'; Convert = { param($d) $d.ToString('yyyy-MM-ddTHH:mm:ssZ') } }
    ) {
        $previous = [cultureinfo]::CurrentCulture
        try {
            foreach ($culture in 'en-US', 'en-GB', 'de-DE') {
                [cultureinfo]::CurrentCulture = $culture
                Format-InTUIDate -DateString (& $Convert ([DateTime]::UtcNow.AddMinutes(-125))) | Should -Be '2h ago'
            }
        }
        finally {
            [cultureinfo]::CurrentCulture = $previous
        }
    }

    It 'Should show a future date as a date' {
        $date = [DateTime]::UtcNow.AddDays(90)
        Format-InTUIDate -DateString $date | Should -Be $date.ToString('yyyy-MM-dd HH:mm', [cultureinfo]::InvariantCulture)
    }

    It 'Should pass through text that is not a date' {
        Format-InTUIDate -DateString 'soon' | Should -Be 'soon'
    }
}

Describe 'Query values' {
    It 'Should encode characters that would end or alter the query' {
        ConvertTo-InTUISafeFilterValue -Value "R&D #1 50%+ O'Neil" | Should -Be "R%26D %231 50%25%2B O''Neil"
    }

    It 'Should escape quotes in a search clause' {
        ConvertTo-InTUISafeSearchValue -Value 'a"b&c' | Should -Be 'a\"b%26c'
    }
}

Describe 'Error codes' {
    It 'Should format <Code> as <Expected>' -ForEach @(
        @{ Code = -2147467259; Expected = '0x80004005' }
        @{ Code = 2147500037; Expected = '0x80004005' }
        @{ Code = 1603; Expected = '0x00000643' }
    ) {
        Format-InTUIErrorCode -ErrorCode $Code | Should -Be $Expected
    }

    It 'Should find a signed code' {
        (Get-InTUIErrorCodeInfo -ErrorCode '-2147467259').Description | Should -Match 'E_FAIL'
    }
}

Describe 'Brackets in text' {
    It 'Should keep brackets that are not style tags' {
        $text = 'param([string]$a) $x[0] [Prod] VPN'
        Get-PlainText (ConvertFrom-InTUIMarkup -Text $text) | Should -Be $text
        Strip-InTUIMarkup -Text "[white]$text[/]" | Should -Be $text
        Get-PlainText (ConvertFrom-InTUIMarkup -Text "[white]$text[/]") | Should -Be $text
    }

    It 'Should measure and draw the same text' -ForEach @(
        @{ Markup = '[grey]Name:[/] [white][Prod] VPN[/]' }
        @{ Markup = '[blue][[x]][/] [bold red]y[/]' }
        @{ Markup = '[red]a [green]b[/] c[/]' }
    ) {
        Strip-InTUIMarkup -Text $Markup | Should -Be (Get-PlainText (ConvertFrom-InTUIMarkup -Text $Markup))
    }

    It 'Should keep brackets when a styled line wraps' {
        $lines = Split-InTUIPanelContentLine -Line '[cyan][Prod] alpha beta gamma[/]' -Width 12
        (Get-PlainText ($lines.Text -join ' ')) | Should -Be '[Prod] alpha beta gamma'
    }
}

Describe 'Policy status' {
    It 'Should group every complianceStatus value' {
        $values = 'unknown', 'notApplicable', 'compliant', 'remediated', 'nonCompliant', 'error', 'conflict', 'notAssigned'
        $summary = Get-InTUIPolicyStatusSummary -Status $values

        $summary.Total | Should -Be 8
        $summary.Succeeded | Should -Be 2
        $summary.Failed | Should -Be 2
        $summary.Conflict | Should -Be 1
        $summary.NotApplicable | Should -Be 2
        $summary.Pending | Should -Be 1
    }

    It 'Should count nothing for an empty list' {
        (Get-InTUIPolicyStatusSummary -Status @()).Total | Should -Be 0
    }
}

Describe 'Defender views' {
    BeforeEach {
        $script:Panels = @()
        Mock Clear-Host { }
        Mock Show-InTUIHeader { }
        Mock Show-InTUIBreadcrumb { }
        Mock Read-InTUIKey { }
        Mock Write-InTUIText { }
        Mock Show-InTUITable { $script:Rows = $Rows }
        Mock Show-InTUILoading { & $ScriptBlock }
        Mock Show-InTUIPanel { $script:Panels += $Content }
    }

    It 'Should read the protection state of one device from its own endpoint' {
        Mock Invoke-InTUIGraphRequest { [pscustomobject]@{ deviceState = 'clean'; realTimeProtectionEnabled = $true } } -ParameterFilter {
            $Uri -eq '/deviceManagement/managedDevices/d1/windowsProtectionState'
        }

        Show-InTUIDefenderPanel -DeviceId 'd1'
        $script:Panels -join "`n" | Should -Match 'Device Health:.*Clean'
    }

    It 'Should count deviceState in the overview' {
        Mock Invoke-InTUIGraphRequest {
            $devices = 'clean', 'critical', 'fullScanPending,rebootPending' | ForEach-Object {
                [pscustomobject]@{ deviceName = $_; windowsProtectionState = [pscustomobject]@{ deviceState = $_ } }
            }
            [pscustomobject]@{ value = @($devices) }
        }

        Show-InTUIDefenderOverview
        $text = $script:Panels -join "`n"
        $text | Should -Match 'Clean:\[/\]\s+1 '
        $text | Should -Match 'Critical:\[/\]\s+1 '
        $text | Should -Match 'Action pending:\[/\]\s+1 '
        @($script:Rows).Count | Should -Be 2
    }

    It 'Should read compliance counts from the policy state summary' {
        Mock Invoke-InTUIGraphRequest { [pscustomobject]@{ enrolledDeviceCount = 10 } } -ParameterFilter { $Uri -like '*managedDeviceOverview' }
        Mock Invoke-InTUIGraphRequest { [pscustomobject]@{ compliantDeviceCount = 7; nonCompliantDeviceCount = 3; errorDeviceCount = 0 } } -ParameterFilter {
            $Uri -like '*deviceCompliancePolicyDeviceStateSummary'
        }

        Mock Show-InTUIMenu { 'Back' }

        Show-InTUIComplianceOverview
        $script:Panels -join "`n" | Should -Match '70%'
    }

    It 'Should say so when only the compliance summary fails to load' {
        Mock Invoke-InTUIGraphRequest { [pscustomobject]@{ enrolledDeviceCount = 10 } } -ParameterFilter { $Uri -like '*managedDeviceOverview' }
        Mock Invoke-InTUIGraphRequest { $null } -ParameterFilter { $Uri -like '*deviceCompliancePolicyDeviceStateSummary' }
        Mock Show-InTUIMenu { 'Back' }

        Show-InTUIComplianceOverview
        $text = $script:Panels -join "`n"
        $text | Should -Match 'could not be loaded'
        $text | Should -Not -Match '%'
    }
}

Describe 'Assignment matching' {
    It 'Should match a direct group and All Users' {
        Test-InTUIAssignmentMatch -Assignments @(New-GroupAssignment 'g1') -GroupIds @('g1') | Should -BeTrue
        Test-InTUIAssignmentMatch -Assignments @(New-GroupAssignment -Type 'allLicensedUsersAssignmentTarget') -GroupIds @() | Should -BeTrue
        Test-InTUIAssignmentMatch -Assignments @(New-GroupAssignment 'g2') -GroupIds @('g1') | Should -BeFalse
    }

    It 'Should let an exclusion win, whatever the order' {
        $include = New-GroupAssignment -Type 'allLicensedUsersAssignmentTarget'
        $exclude = New-GroupAssignment 'g1' 'exclusionGroupAssignmentTarget'
        Test-InTUIAssignmentMatch -Assignments @($include, $exclude) -GroupIds @('g1') | Should -BeFalse
        Test-InTUIAssignmentMatch -Assignments @($exclude, $include) -GroupIds @('g1') | Should -BeFalse
        Test-InTUIAssignmentMatch -Assignments @($exclude, $include) -GroupIds @('g2') | Should -BeTrue
    }

    It 'Should not report an excluded group as an overlap' {
        $policies = @(
            New-Policy 'A' @(New-GroupAssignment 'g1')
            New-Policy 'B' @(New-GroupAssignment 'g1' 'exclusionGroupAssignmentTarget')
        )
        @(Find-InTUIAssignmentOverlaps -Policies $policies).Count | Should -Be 0
    }

    It 'Should report a shared group, and accept no policies' {
        $policies = @(New-Policy 'A' @(New-GroupAssignment 'g1'); New-Policy 'B' @(New-GroupAssignment 'g1'))
        @(Find-InTUIAssignmentOverlaps -Policies $policies).Count | Should -Be 1
        @(Find-InTUIAssignmentOverlaps -Policies @()).Count | Should -Be 0
    }
}

Describe 'User devices menu' {
    BeforeEach {
        foreach ($command in 'Clear-Host', 'Show-InTUIHeader', 'Show-InTUIBreadcrumb', 'Read-InTUIKey', 'Show-InTUITable', 'Render-InTUITable', 'Show-InTUIStatusBar', 'Show-InTUISortableTable') {
            if (Get-Command $command -ErrorAction SilentlyContinue) { Mock $command { } }
        }
        Mock Show-InTUILoading { & $ScriptBlock }
        Mock Show-InTUIDeviceDetail { $script:Opened = $DeviceId }
        $script:Opened = $null
    }

    It 'Should offer the device and Back as two entries when there is one device' {
        Mock Invoke-InTUIGraphRequest { [pscustomobject]@{ value = @([pscustomobject]@{ id = 'd1'; deviceName = 'PC1' }) } }
        Mock Show-InTUIMenu { $script:Offered = $Choices; $Choices[0] }

        Show-InTUIUserDevices -UserId 'u1' -UserName 'User'
        $script:Offered | Should -Be @('PC1', 'Back')
        $script:Opened | Should -Be 'd1'
    }

    It 'Should open the chosen device when two share a name' {
        Mock Invoke-InTUIGraphRequest {
            [pscustomobject]@{ value = @([pscustomobject]@{ id = 'd1'; deviceName = 'PC' }, [pscustomobject]@{ id = 'd2'; deviceName = 'PC' }) }
        }
        Mock Show-InTUIMenu { $Choices[1] }

        Show-InTUIUserDevices -UserId 'u1' -UserName 'User'
        $script:Opened | Should -Be 'd2'
    }
}

Describe 'Export-InTUIData' {
    BeforeEach {
        Mock Write-InTUIText { }
        $script:File = Join-Path $TestDrive "$([guid]::NewGuid()).json"
    }

    It 'Should write nothing and raise an error when a later page fails' {
        Mock Invoke-MgGraphRequest {
            if ($Uri -match 'page2') { throw 'gateway timeout' }
            [pscustomobject]@{ value = @([pscustomobject]@{ id = 1 }); '@odata.nextLink' = 'https://graph.microsoft.com/beta/x?page2' }
        }

        Export-InTUIData -Type Devices -Format JSON -OutputPath $script:File -ErrorAction SilentlyContinue -ErrorVariable exportError
        $exportError | Should -Not -BeNullOrEmpty
        Test-Path $script:File | Should -BeFalse
    }

    It 'Should write an array for a single item' {
        Mock Invoke-MgGraphRequest { [pscustomobject]@{ value = @([pscustomobject]@{ id = 1 }) } }

        Export-InTUIData -Type Devices -Format JSON -OutputPath $script:File
        (Get-Content $script:File -Raw).TrimStart() | Should -Match '^\['
    }
}

Describe 'Start-InTUI connection reuse' {
    BeforeEach {
        foreach ($command in 'Initialize-InTUILog', 'Initialize-InTUIConfig', 'Initialize-InTUICache') { Mock $command { } }
        function Initialize-InTUIHistory { }
        Mock Get-MgContext { [pscustomobject]@{ TenantId = 't1'; ClientId = 'c1'; Account = 'a'; Environment = 'Global' } }
        # Returning no connection stops Start-InTUI before the main menu
        Mock Connect-InTUI { $false }
        Mock Show-InTUIHeader { throw 'main menu reached' }
        Mock Clear-Host { }
    }

    It 'Should reconnect for another <Name>' -ForEach @(
        @{ Name = 'tenant'; Params = @{ TenantId = 't2' } }
        @{ Name = 'app'; Params = @{ ClientId = 'c2' } }
        @{ Name = 'cloud'; Params = @{ Environment = 'USGov' } }
    ) {
        Start-InTUI @Params
        Should -Invoke Connect-InTUI -Times 1 -Exactly
    }

    It 'Should reuse the session with <Name>' -ForEach @(
        @{ Name = 'no parameters'; Params = @{} }
        @{ Name = 'the same tenant'; Params = @{ TenantId = 't1' } }
        @{ Name = 'SkipConnect'; Params = @{ SkipConnect = $true } }
    ) {
        $script:Connected = $false
        { Start-InTUI @Params } | Should -Throw 'main menu reached'
        Should -Invoke Connect-InTUI -Times 0 -Exactly
        $script:Connected | Should -BeTrue
    }

    It 'Should stop when the secrets file is missing' {
        Start-InTUI -SecretsFile (Join-Path $TestDrive 'none') -ErrorAction SilentlyContinue -ErrorVariable secretsError
        $secretsError | Should -Not -BeNullOrEmpty
        Should -Invoke Connect-InTUI -Times 0 -Exactly
    }
}

Describe 'Failed connection to a saved profile' {
    It 'Should return false even though Disconnect-MgGraph outputs the old context' {
        Mock Show-InTUIConnectionWizard { @{ FromProfile = $true; Profile = [pscustomobject]@{ TenantId = 't'; Environment = 'Global' } } }
        Mock Disconnect-MgGraph { [pscustomobject]@{ TenantId = 'old' } }
        Mock Show-InTUILoading { $false }
        Mock Clear-Host { }
        Mock Show-InTUIHeader { }
        Mock Write-InTUIText { }

        Connect-InTUI -Interactive | Should -BeExactly $false
    }
}

Describe 'Menu entries' {
    It 'Should open <Function> from <Entry>' -ForEach @(
        @{ Entry = 'Tenant Health'; Function = 'Show-InTUITenantHealthSummary' }
        @{ Entry = 'Tenant Profiles'; Function = 'Show-InTUITenantSwitcher' }
    ) {
        foreach ($command in 'Initialize-InTUILog', 'Initialize-InTUIConfig', 'Initialize-InTUICache', 'Clear-Host', 'Show-InTUIHeader',
            'Show-InTUIBreadcrumb', 'Show-InTUIDashboard', 'Write-InTUIText', $Function) { Mock $command { } }
        function Initialize-InTUIHistory { }
        $script:HasArrowKeySupport = $false
        $script:Calls = 0
        Mock Get-MgContext { [pscustomobject]@{ TenantId = 't1'; Account = 'a'; Environment = 'Global' } }
        Mock Show-InTUIMenuClassic {
            $script:Calls++
            [array]::IndexOf($Choices, $(if ($script:Calls -eq 1) { $Entry } else { 'Exit' }))
        }

        Start-InTUI
        Should -Invoke $Function -Times 1 -Exactly
    }

    It 'Should offer dependencies for <Type>: <Expected>' -ForEach @(
        @{ Type = 'win32LobApp'; Expected = $true }
        @{ Type = 'win32CatalogApp'; Expected = $true }
        @{ Type = 'iosStoreApp'; Expected = $false }
    ) {
        foreach ($command in 'Clear-Host', 'Show-InTUIHeader', 'Show-InTUIBreadcrumb', 'Show-InTUIPanel', 'Show-InTUIWin32AppDependencies') { Mock $command { } }
        function Add-InTUIHistoryEntry { }
        Mock Show-InTUILoading { & $ScriptBlock }
        Mock Invoke-InTUIGraphRequest { [pscustomobject]@{ displayName = 'App'; '@odata.type' = "#microsoft.graph.$Type" } }
        $script:Calls = 0
        Mock Show-InTUIMenu {
            $script:Calls++
            if ($script:Calls -eq 1 -and $Choices -contains 'View Dependencies & Supersedence') { return 'View Dependencies & Supersedence' }
            'Back to Apps'
        }

        Show-InTUIAppDetail -AppId 'app-1'
        Should -Invoke Show-InTUIWin32AppDependencies -Times ([int]$Expected) -Exactly
    }
}

Describe 'Win32 app relationships' {
    BeforeEach {
        foreach ($command in 'Clear-Host', 'Show-InTUIHeader', 'Show-InTUIBreadcrumb', 'Read-InTUIKey', 'Show-InTUIError') { Mock $command { } }
        Mock Show-InTUILoading { & $ScriptBlock }
        Mock Show-InTUITable { $script:Rows = $Rows }
    }

    It 'Should tell type and direction apart' {
        Mock Invoke-InTUIGraphRequest {
            $rel = {
                param($Type, $Target, $Props)
                [pscustomobject](@{ '@odata.type' = "#microsoft.graph.mobileApp$Type"; targetType = $Target; targetDisplayName = 'Other' } + $Props)
            }
            [pscustomobject]@{ value = @(
                    & $rel 'Dependency' 'child' @{ dependencyType = 'autoInstall' }
                    & $rel 'Dependency' 'parent' @{ dependencyType = 'detect' }
                    & $rel 'Supersedence' 'child' @{ supersedenceType = 'replace' }
                    & $rel 'Supersedence' 'parent' @{ supersedenceType = 'update' }
                ) }
        }

        Show-InTUIWin32AppDependencies -AppId 'app-1' -AppName 'App'
        $script:Rows | ForEach-Object { $_[0] } | Should -Be @('Depends on', 'Required by', 'Supersedes', 'Superseded by')
        $script:Rows | ForEach-Object { $_[3] } | Should -Be @('Auto install', 'Detect only', 'Replace (uninstall previous)', 'Update')
    }

    It 'Should report a failed request as an error' {
        Mock Invoke-InTUIGraphRequest { $null }
        Show-InTUIWin32AppDependencies -AppId 'app-1'
        Should -Invoke Show-InTUIError -Times 1 -Exactly
    }
}

Describe 'Tenant health' {
    BeforeEach {
        foreach ($command in 'Clear-Host', 'Show-InTUIHeader', 'Show-InTUIBreadcrumb', 'Read-InTUIKey', 'Show-InTUIWarning') { Mock $command { } }
        Mock Show-InTUILoading { & $ScriptBlock }
        Mock Show-InTUIPanel { $script:Panel = Strip-InTUIMarkup -Text $Content }
        $script:Panel = $null
    }

    It 'Should show the tenant and its compliance rate' {
        Mock Invoke-InTUIGraphRequest {
            switch -Wildcard ($Uri) {
                '/organization*' {
                    [pscustomobject]@{ value = @([pscustomobject]@{ displayName = 'Contoso'; verifiedDomains = @([pscustomobject]@{ name = 'contoso.com'; isDefault = $true }) }) }
                }
                '*Overview' { [pscustomobject]@{ enrolledDeviceCount = 20 } }
                '*Summary' { [pscustomobject]@{ compliantDeviceCount = 9; nonCompliantDeviceCount = 1 } }
            }
        }

        Show-InTUITenantHealthSummary
        $script:Panel | Should -Match 'Contoso'
        $script:Panel | Should -Match 'contoso\.com'
        $script:Panel | Should -Match 'Compliance Rate:\s+90%'
    }

    It 'Should show N/A, not 0%, when compliance data is missing' {
        Mock Invoke-InTUIGraphRequest { if ($Uri -like '*Overview') { [pscustomobject]@{ enrolledDeviceCount = 20 } } }
        Show-InTUITenantHealthSummary
        $script:Panel | Should -Match 'Compliance Rate:\s+N/A'
    }

    It 'Should warn when nothing loads' {
        Mock Invoke-InTUIGraphRequest { $null }
        Show-InTUITenantHealthSummary
        Should -Invoke Show-InTUIWarning -Times 1 -Exactly
        $script:Panel | Should -BeNullOrEmpty
    }
}

Describe 'Tenant profiles' {
    BeforeEach {
        foreach ($command in 'Clear-Host', 'Show-InTUIHeader', 'Show-InTUIBreadcrumb', 'Read-InTUIKey', 'Show-InTUIInfo', 'Show-InTUISuccess', 'Disconnect-MgGraph') { Mock $command { } }
        $script:TenantProfilePath = Join-Path $TestDrive "$([guid]::NewGuid()).json"
        $script:Connected = $true
        $script:TenantId = 't1'
        $script:Account = 'a1'
        $script:CloudEnvironment = 'Global'
    }

    It 'Should save the first profile, switch to another, and update it' {
        Mock Read-InTUITextInput { 'One' }
        Mock Show-InTUIMenu { 'Save Current Tenant' }
        Show-InTUITenantSwitcher
        @(Get-InTUITenantProfiles).Label | Should -Be 'One'

        $script:TenantId = 't2'
        Mock Connect-InTUI { $script:TenantId = $TenantId; $script:Account = 'new'; $true }
        Mock Show-InTUIMenu { $Choices[0] }
        Show-InTUITenantSwitcher
        Should -Invoke Connect-InTUI -Times 1 -Exactly -ParameterFilter { $TenantId -eq 't1' }
        @(Get-InTUITenantProfiles).Account | Should -Be 'new'
    }

    It 'Should do nothing on Back' {
        Mock Connect-InTUI { }
        Mock Show-InTUIMenu { 'Back' }
        Show-InTUITenantSwitcher | Should -BeNullOrEmpty
        Should -Invoke Connect-InTUI -Times 0 -Exactly
    }
}

Describe 'Log location' {
    It 'Should create the log in the InTUI folder, not in the current one' {
        $script:LogDirectory = Join-Path $TestDrive 'logs'
        $work = New-Item (Join-Path $TestDrive 'work') -ItemType Directory
        Push-Location $work
        try {
            Initialize-InTUILog
            Split-Path $script:LogFilePath | Should -Be $script:LogDirectory
            Test-Path $script:LogFilePath | Should -BeTrue
            @(Get-ChildItem $work).Count | Should -Be 0
        }
        finally {
            Pop-Location
            $script:LogFilePath = $null
        }
    }

    It 'Should default to .intui_logs in the user profile' {
        & { . "$ProjectRoot/Private/Logging.ps1"; $script:LogDirectory } | Should -Be (Join-Path $HOME '.intui_logs')
    }
}
