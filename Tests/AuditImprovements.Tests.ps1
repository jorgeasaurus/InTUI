#Requires -Modules Pester

<#
.SYNOPSIS
    Unit tests covering audit improvements: Graph 429/503/504 retry, Defender overview,
    unwired feature menus, list pagination, PIM timezone handling, assignment conflicts,
    markup escaping, border colors, app filters, and dotenv quote stripping.
#>

BeforeAll {
    . "$PSScriptRoot/TestBootstrap.ps1"
    . $InTUITestBootstrap
    . "$ProjectRoot/Public/Start-InTUI.ps1"
    . "$ProjectRoot/Public/Connect-InTUI.ps1"

    $script:Connected = $true
    $script:LogFilePath = $null

    function New-InTUITestHttpErrorRecord {
        param(
            [Parameter(Mandatory)]
            [int]$StatusCode,

            [Parameter()]
            [hashtable]$Headers = @{},

            [Parameter()]
            [string]$Message = "HTTP $StatusCode"
        )

        $ex = [System.Exception]::new($Message)
        $response = [pscustomobject]@{
            StatusCode   = [System.Net.HttpStatusCode]$StatusCode
            ReasonPhrase = $Message
            Headers      = $Headers
        }
        $ex | Add-Member -NotePropertyName Response -NotePropertyValue $response -Force
        return [System.Management.Automation.ErrorRecord]::new(
            $ex,
            "HttpError$StatusCode",
            [System.Management.Automation.ErrorCategory]::InvalidOperation,
            $null
        )
    }
}

Describe 'Graph 429/503/504 retry and markup escaping' {
    BeforeEach {
        $script:Connected = $true
        $script:CacheEnabled = $false
        $script:RetryDelays = [System.Collections.Generic.List[int]]::new()
        Mock Wait-InTUIRetryDelay {
            param([int]$Seconds)
            $script:RetryDelays.Add($Seconds)
        }
        Mock Write-InTUIText { }
    }

    It 'Should retry HTTP 429 honoring Retry-After header and succeed' {
        $script:CallCount = 0
        Mock Invoke-MgGraphRequest {
            $script:CallCount++
            if ($script:CallCount -eq 1) {
                $PSCmdlet.ThrowTerminatingError((New-InTUITestHttpErrorRecord -StatusCode 429 -Headers @{ 'Retry-After' = '7' } -Message 'Too Many Requests'))
            }
            return [pscustomobject]@{ value = @([pscustomobject]@{ id = 'ok' }) }
        }

        $result = Invoke-InTUIGraphRequest -Uri '/users'

        $result.value[0].id | Should -Be 'ok'
        $script:CallCount | Should -Be 2
        @($script:RetryDelays) | Should -Be @(7)
    }

    It 'Should retry HTTP 503 and 504 with exponential backoff' {
        $script:CallCount = 0
        Mock Invoke-MgGraphRequest {
            $script:CallCount++
            if ($script:CallCount -eq 1) {
                $PSCmdlet.ThrowTerminatingError((New-InTUITestHttpErrorRecord -StatusCode 503 -Message 'Service Unavailable'))
            }
            if ($script:CallCount -eq 2) {
                $PSCmdlet.ThrowTerminatingError((New-InTUITestHttpErrorRecord -StatusCode 504 -Message 'Gateway Timeout'))
            }
            return [pscustomobject]@{ id = 'recovered' }
        }

        $result = Invoke-InTUIGraphRequest -Uri '/users/1'

        $result.id | Should -Be 'recovered'
        $script:CallCount | Should -Be 3
        @($script:RetryDelays) | Should -Be @(2, 4)
    }

    It 'Should not retry mutating POST requests on HTTP 503 or 504' {
        $script:CallCount = 0
        Mock Invoke-MgGraphRequest {
            $script:CallCount++
            $PSCmdlet.ThrowTerminatingError((New-InTUITestHttpErrorRecord -StatusCode 504 -Message 'Gateway Timeout'))
        }

        $result = Invoke-InTUIGraphRequest -Uri '/deviceManagement/managedDevices/d1/rebootNow' -Method POST -Beta

        $result | Should -BeNullOrEmpty
        $script:CallCount | Should -Be 1
        @($script:RetryDelays).Count | Should -Be 0
    }

    It 'Should retry read-only report POST requests on HTTP 503' {
        $script:CallCount = 0
        Mock Invoke-MgGraphRequest {
            $script:CallCount++
            if ($script:CallCount -eq 1) {
                $PSCmdlet.ThrowTerminatingError((New-InTUITestHttpErrorRecord -StatusCode 503 -Message 'Service Unavailable'))
            }
            return [pscustomobject]@{ Values = @() }
        }

        $result = Invoke-InTUIGraphRequest -Uri '/deviceManagement/reports/retrieveDeviceAppInstallationStatusReport' -Method POST -Body @{ top = 10 } -Beta

        $result | Should -Not -BeNullOrEmpty
        $script:CallCount | Should -Be 2
        @($script:RetryDelays) | Should -Be @(2)
    }

    It 'Should not retry non-transient HTTP 404 errors' {
        $script:CallCount = 0
        Mock Invoke-MgGraphRequest {
            $script:CallCount++
            $PSCmdlet.ThrowTerminatingError((New-InTUITestHttpErrorRecord -StatusCode 404 -Message 'Not Found'))
        }

        $result = Invoke-InTUIGraphRequest -Uri '/users/missing'

        $result | Should -BeNullOrEmpty
        $script:CallCount | Should -Be 1
        @($script:RetryDelays).Count | Should -Be 0
    }

    It 'Should escape markup brackets in Graph API error output' {
        $script:CapturedErrorOutput = $null
        Mock Write-InTUIText {
            param($Text)
            $script:CapturedErrorOutput = $Text
        }
        Mock Invoke-MgGraphRequest {
            throw 'Bad filter [red]inject[/] value'
        }

        $null = Invoke-InTUIGraphRequest -Uri '/users'

        $script:CapturedErrorOutput | Should -Match '\[\[red\]\]inject\[\[/\]\]'
    }
}

Describe 'Defender overview query, pagination, fallback, and malware classification' {
    BeforeEach {
        $script:Panels = @()
        $script:Rows = @()
        $script:CapturedUris = [System.Collections.Generic.List[string]]::new()
        Mock Clear-Host { }
        Mock Show-InTUIHeader { }
        Mock Show-InTUIBreadcrumb { }
        Mock Read-InTUIKey { }
        Mock Write-InTUIText { }
        Mock Show-InTUIWarning { }
        Mock Show-InTUITable { $script:Rows = $Rows }
        Mock Show-InTUILoading { & $ScriptBlock }
        Mock Show-InTUIPanel { $script:Panels += $Content }
    }

    It 'Should use $expand instead of $select=windowsProtectionState, fall back per-device, and classify malwareDetected' {
        $script:DefenderAllUsed = $false
        Mock Invoke-InTUIGraphRequest {
            $script:CapturedUris.Add($Uri)
            if ($Uri -match '^/deviceManagement/managedDevices\?') {
                $script:DefenderAllUsed = [bool]$All
                $Uri | Should -Not -Match '\$select=[^&]*windowsProtectionState'
                $Uri | Should -Match '\$expand=windowsProtectionState'
                return @(
                    [pscustomobject]@{
                        id                     = 'd1'
                        deviceName             = 'WIN-CLEAN'
                        windowsProtectionState = [pscustomobject]@{ deviceState = 'clean'; realTimeProtectionEnabled = $true }
                    }
                    [pscustomobject]@{
                        id                     = 'd2'
                        deviceName             = 'WIN-MALWARE'
                        windowsProtectionState = $null
                    }
                )
            }
            if ($Uri -eq '/deviceManagement/managedDevices/d2/windowsProtectionState') {
                return [pscustomobject]@{
                    deviceState               = 'malwareDetected'
                    realTimeProtectionEnabled = $true
                }
            }
        }

        Show-InTUIDefenderOverview

        $script:DefenderAllUsed | Should -BeTrue
        $panelText = $script:Panels -join "`n"
        $panelText | Should -Match 'Clean:\[/\]\s+1 '
        $panelText | Should -Match 'Malware detected:\[/\]\s+1 '
        $panelText | Should -Match 'Unknown:\[/\]\s+0 '
        @($script:Rows).Count | Should -Be 1
        $script:Rows[0][0] | Should -Be 'WIN-MALWARE'
        $script:Rows[0][1] | Should -Be '[red bold]Malware Detected[/]'
        $script:CapturedUris | Should -Contain '/deviceManagement/managedDevices/d2/windowsProtectionState'
    }

    It 'Should fall back to unexpanded managedDevices list when $expand=windowsProtectionState fails' {
        Mock Invoke-InTUIGraphRequest {
            $script:CapturedUris.Add($Uri)
            if ($Uri -match '\$expand=windowsProtectionState') {
                return $null
            }
            if ($Uri -match '^/deviceManagement/managedDevices\?') {
                return @(
                    [pscustomobject]@{ id = 'd3'; deviceName = 'WIN-FALLBACK' }
                )
            }
            if ($Uri -eq '/deviceManagement/managedDevices/d3/windowsProtectionState') {
                return [pscustomobject]@{
                    deviceState               = 'clean'
                    realTimeProtectionEnabled = $true
                }
            }
        }

        Show-InTUIDefenderOverview

        $panelText = $script:Panels -join "`n"
        $panelText | Should -Match 'Clean:\[/\]\s+1 '
        $script:CapturedUris | Should -Contain '/deviceManagement/managedDevices/d3/windowsProtectionState'
    }
}

Describe 'Wired menu features' {
    BeforeEach {
        foreach ($cmd in 'Clear-Host', 'Show-InTUIHeader', 'Show-InTUIBreadcrumb', 'Read-InTUIKey', 'Show-InTUIInfo', 'Show-InTUISuccess') {
            Mock $cmd { }
        }
    }

    It 'Should launch Show-InTUIAppProtectionView from Apps menu' {
        $script:AppsMenuCalls = 0
        Mock Show-InTUIAppProtectionView { }
        Mock Show-InTUIMenu {
            $script:AppsMenuCalls++
            if ($script:AppsMenuCalls -eq 1) {
                $Choices | Should -Contain 'App Protection & VPP'
                return 'App Protection & VPP'
            }
            return 'Back to Home'
        }

        Show-InTUIAppsView

        Should -Invoke Show-InTUIAppProtectionView -Times 1 -Exactly
    }

    It 'Should launch Invoke-InTUIBulkDeviceAction from Devices menu' {
        $script:DevicesMenuCalls = 0
        Mock Invoke-InTUIBulkDeviceAction { }
        Mock Show-InTUIMenu {
            $script:DevicesMenuCalls++
            if ($script:DevicesMenuCalls -eq 1) {
                $Choices | Should -Contain 'Bulk Device Actions'
                return 'Bulk Device Actions'
            }
            return 'Back to Home'
        }

        Show-InTUIDevicesView

        Should -Invoke Invoke-InTUIBulkDeviceAction -Times 1 -Exactly
    }

    It 'Should allow removing a saved tenant profile from Show-InTUITenantSwitcher' {
        $script:TenantProfilePath = Join-Path $TestDrive "$([guid]::NewGuid()).json"
        $script:Connected = $true
        $script:TenantId = 't1'
        $script:Account = 'admin@contoso.com'
        $script:CloudEnvironment = 'Global'

        Save-InTUITenantProfile -Label 'Contoso'
        @(Get-InTUITenantProfiles).Count | Should -Be 1

        $script:TenantMenuCall = 0
        Mock Show-InTUIMenu {
            $script:TenantMenuCall++
            if ($script:TenantMenuCall -eq 1) {
                $Choices | Should -Contain 'Remove Saved Profile'
                return 'Remove Saved Profile'
            }
            return $Choices[0]
        }
        Mock Show-InTUIConfirm { return $true }

        Show-InTUITenantSwitcher

        @(Get-InTUITenantProfiles).Count | Should -Be 0
    }
}

Describe 'Interactive list pagination' {
    It 'Should advance and rewind pagination state cleanly' {
        $state = New-InTUIPaginationState
        $state.PageIndex | Should -Be 0

        Update-InTUIPaginationState -State $state -Selection 'Next Page' -NextLink 'https://graph.microsoft.com/beta/devices?page=2' | Should -BeTrue
        $state.PageIndex | Should -Be 1
        $state.PageUris[1] | Should -Be 'https://graph.microsoft.com/beta/devices?page=2'

        Update-InTUIPaginationState -State $state -Selection 'Previous Page' -NextLink $null | Should -BeTrue
        $state.PageIndex | Should -Be 0

        Update-InTUIPaginationState -State $state -Selection 'Back' -NextLink $null | Should -BeFalse
    }

    It 'Should query NextLink directly without duplicating query parameters in Get-InTUIPagedResults' {
        $script:CapturedUri = $null
        Mock Invoke-InTUIGraphRequest {
            param([string]$Uri)
            $script:CapturedUri = $Uri
            return [pscustomobject]@{ value = @([pscustomobject]@{ id = '2' }) }
        }

        $nextUrl = 'https://graph.microsoft.com/beta/deviceManagement/managedDevices?$skiptoken=abc'
        $page = Get-InTUIPagedResults -Uri '/deviceManagement/managedDevices' -Beta -PageSize 25 -Select 'id' -NextLink $nextUrl

        $script:CapturedUri | Should -Be $nextUrl
        $page.Results.Count | Should -Be 1
    }

    It 'Should navigate forward and backward through pages in Show-InTUIDeviceList' {
        foreach ($cmd in 'Clear-Host', 'Show-InTUIHeader', 'Show-InTUIBreadcrumb', 'Show-InTUIStatusBar') { Mock $cmd { } }
        Mock Show-InTUILoading { & $ScriptBlock }

        $script:RequestedNextLinks = [System.Collections.Generic.List[object]]::new()
        Mock Get-InTUIPagedResults {
            param($NextLink)
            $script:RequestedNextLinks.Add($NextLink)
            if ($NextLink -eq 'https://graph.microsoft.com/beta/devices?page=2') {
                return @{
                    Results    = @([pscustomobject]@{ id = 'd2'; deviceName = 'PC-2'; operatingSystem = 'Windows'; complianceState = 'compliant' })
                    NextLink   = $null
                    TotalCount = 2
                }
            }
            return @{
                Results    = @([pscustomobject]@{ id = 'd1'; deviceName = 'PC-1'; operatingSystem = 'Windows'; complianceState = 'compliant' })
                NextLink   = 'https://graph.microsoft.com/beta/devices?page=2'
                TotalCount = 2
            }
        }

        $script:MenuStep = 0
        Mock Show-InTUIMenu {
            $script:MenuStep++
            if ($script:MenuStep -eq 1) {
                $Choices | Should -Contain 'Next Page'
                $Choices | Should -Not -Contain 'Previous Page'
                return 'Next Page'
            }
            if ($script:MenuStep -eq 2) {
                $Choices | Should -Contain 'Previous Page'
                $Choices | Should -Not -Contain 'Next Page'
                return 'Previous Page'
            }
            return 'Back'
        }

        Show-InTUIDeviceList

        $script:RequestedNextLinks.Count | Should -Be 3
        $script:RequestedNextLinks[0] | Should -BeNullOrEmpty
        $script:RequestedNextLinks[1] | Should -Be 'https://graph.microsoft.com/beta/devices?page=2'
        $script:RequestedNextLinks[2] | Should -BeNullOrEmpty
    }

    It 'Should rewind to previous page instead of exiting when a later page returns empty or fails' {
        foreach ($cmd in 'Clear-Host', 'Show-InTUIHeader', 'Show-InTUIBreadcrumb', 'Show-InTUIStatusBar', 'Show-InTUIWarning', 'Read-InTUIKey') { Mock $cmd { } }
        Mock Show-InTUILoading { & $ScriptBlock }

        Mock Get-InTUIPagedResults {
            param($NextLink)
            if ($NextLink -eq 'https://graph.microsoft.com/beta/devices?page=2') {
                return @{ Results = @(); NextLink = $null; TotalCount = 0 }
            }
            return @{
                Results    = @([pscustomobject]@{ id = 'd1'; deviceName = 'PC-1'; operatingSystem = 'Windows'; complianceState = 'compliant' })
                NextLink   = 'https://graph.microsoft.com/beta/devices?page=2'
                TotalCount = 2
            }
        }

        $script:RewindMenuCalls = 0
        Mock Show-InTUIMenu {
            $script:RewindMenuCalls++
            if ($script:RewindMenuCalls -eq 1) { return 'Next Page' }
            return 'Back'
        }

        Show-InTUIDeviceList

        $script:RewindMenuCalls | Should -Be 2
        Should -Invoke Show-InTUIWarning -Times 1 -Exactly
    }
}

Describe 'PIM active duration UTC conversion' {
    It 'Should treat Unspecified DateTime StartDateTime as UTC' {
        $nowUtc = [DateTime]::SpecifyKind([datetime]'2026-06-01T12:10:00', [DateTimeKind]::Utc)
        $startUnspecified = [DateTime]::SpecifyKind([datetime]'2026-06-01T12:00:00', [DateTimeKind]::Unspecified)
        $role = [pscustomobject]@{ StartDateTime = $startUnspecified }

        $duration = Get-InTUIPimRoleActiveDuration -Role $role -Now $nowUtc

        $duration | Should -Be ([timespan]::FromMinutes(10))
    }
}

Describe 'Assignment conflict platform matching and All Devices / All Users targets' {
    BeforeEach {
        Mock Invoke-InTUIGraphRequest { [pscustomobject]@{ displayName = 'Sales Group' } }
    }

    It 'Should not flag policies targeting different platforms on the same group' {
        $policies = @(
            [pscustomobject]@{
                id          = 'p1'
                name        = 'Win Settings'
                platforms   = 'windows10'
                assignments = @([pscustomobject]@{ target = [pscustomobject]@{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = 'g1' } })
            }
            [pscustomobject]@{
                id          = 'p2'
                name        = 'Mac Settings'
                platforms   = 'macOS'
                assignments = @([pscustomobject]@{ target = [pscustomobject]@{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = 'g1' } })
            }
        )

        @(Find-InTUIAssignmentOverlaps -Policies $policies).Count | Should -Be 0
    }

    It 'Should detect Settings Catalog vs legacy conflict on the same platform and detect All Devices / All Users overlaps' {
        $policies = @(
            [pscustomobject]@{
                id          = 'p1'
                name        = 'Catalog Win'
                platforms   = 'windows10'
                assignments = @(
                    [pscustomobject]@{ target = [pscustomobject]@{ '@odata.type' = '#microsoft.graph.allDevicesAssignmentTarget' } }
                    [pscustomobject]@{ target = [pscustomobject]@{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = 'g1' } }
                )
            }
            [pscustomobject]@{
                id            = 'p2'
                displayName   = 'Legacy Win'
                '@odata.type' = '#microsoft.graph.windows10GeneralConfiguration'
                assignments   = @(
                    [pscustomobject]@{ target = [pscustomobject]@{ '@odata.type' = '#microsoft.graph.allDevicesAssignmentTarget' } }
                    [pscustomobject]@{ target = [pscustomobject]@{ '@odata.type' = '#microsoft.graph.groupAssignmentTarget'; groupId = 'g1' } }
                )
            }
            [pscustomobject]@{
                id          = 'p3'
                name        = 'Users Policy A'
                platforms   = 'windows10'
                assignments = @([pscustomobject]@{ target = [pscustomobject]@{ '@odata.type' = '#microsoft.graph.allLicensedUsersAssignmentTarget' } })
            }
            [pscustomobject]@{
                id          = 'p4'
                name        = 'Users Policy B'
                platforms   = 'windows10'
                assignments = @([pscustomobject]@{ target = [pscustomobject]@{ '@odata.type' = '#microsoft.graph.allLicensedUsersAssignmentTarget' } })
            }
        )

        $conflicts = @(Find-InTUIAssignmentOverlaps -Policies $policies)

        $conflicts.Count | Should -Be 3
        $conflicts.GroupName | Should -Contain 'All Devices'
        $conflicts.GroupName | Should -Contain 'All Users'
        $conflicts.GroupName | Should -Contain 'Sales Group'
        ($conflicts | Select-Object -ExpandProperty Platform -Unique) | Should -Be @('Windows')
    }
}

Describe 'Polish: quotes, colors, app filters, and markup escaping' {
    It 'Should strip matching quotes from SecretsFile values in Start-InTUI' {
        $secretsPath = Join-Path $TestDrive 'test.secrets'
        @(
            'TENANT_ID="tenant-quoted"'
            "CLIENT_ID='client-single-quoted'"
            'CLIENT_SECRET="secret-value"'
        ) | Set-Content -Path $secretsPath

        foreach ($cmd in 'Initialize-InTUILog', 'Initialize-InTUIConfig', 'Initialize-InTUICache') { Mock $cmd { } }
        function Initialize-InTUIHistory { }
        Mock Get-MgContext { $null }
        $script:CapturedConnectParams = $null
        Mock Connect-InTUI {
            param($TenantId, $ClientId, $ClientSecret, $Environment)
            $script:CapturedConnectParams = @{ TenantId = $TenantId; ClientId = $ClientId; ClientSecret = $ClientSecret }
            return $false
        }

        Start-InTUI -SecretsFile $secretsPath

        $script:CapturedConnectParams.TenantId | Should -Be 'tenant-quoted'
        $script:CapturedConnectParams.ClientId | Should -Be 'client-single-quoted'
        $script:CapturedConnectParams.ClientSecret | Should -Be 'secret-value'
    }

    It 'Should format Win32 minimumSupportedOperatingSystem objects and map WinGet / macOS PKG types' {
        $minOs = [pscustomobject]@{
            '@odata.type' = '#microsoft.graph.windowsMinimumOperatingSystem'
            v10_1903      = $true
            v10_2004      = $false
        }

        Format-InTUIMinimumOperatingSystem -MinimumOS $minOs | Should -Be '10 1903'
        Format-InTUIMinimumOperatingSystem -MinimumOS $null | Should -Be 'N/A'
        Get-InTUIAppTypeFriendlyName -ODataType '#microsoft.graph.winGetApp' | Should -Be 'WinGet'
        Get-InTUIAppTypeFriendlyName -ODataType '#microsoft.graph.macOSPkgApp' | Should -Be 'macOS PKG'
    }

    It 'Should include winGetApp in Windows filter and macOSPkgApp in macOS filter' {
        foreach ($cmd in 'Clear-Host', 'Show-InTUIHeader', 'Show-InTUIBreadcrumb', 'Show-InTUIWarning', 'Read-InTUIKey') { Mock $cmd { } }
        Mock Show-InTUILoading { & $ScriptBlock }

        $script:CapturedFilters = [System.Collections.Generic.List[string]]::new()
        Mock Get-InTUIPagedResults {
            param($Filter)
            $script:CapturedFilters.Add($Filter)
            return @{ Results = @(); NextLink = $null; TotalCount = 0 }
        }

        Show-InTUIAppList -PlatformFilter 'windows'
        Show-InTUIAppList -PlatformFilter 'macos'

        $script:CapturedFilters[0] | Should -Match "microsoft\.graph\.winGetApp"
        $script:CapturedFilters[1] | Should -Match "microsoft\.graph\.macOSPkgApp"
    }

    It 'Should render DarkOrange and Cyan1 border colors distinctly in Render-InTUITable' {
        $palette = Get-InTUIColorPalette
        $script:TableLines = [System.Collections.Generic.List[string]]::new()
        Mock Get-InTUIConsoleInnerWidth { 60 }
        Mock Write-Host {
            param($Object)
            $script:TableLines.Add([string]$Object)
        }

        Render-InTUITable -Title 'Orange Table' -Columns @('Col') -Rows @(, @('Val')) -BorderColor DarkOrange
        $orangeHeader = $script:TableLines[0]

        $script:TableLines.Clear()
        Render-InTUITable -Title 'Cyan Table' -Columns @('Col') -Rows @(, @('Val')) -BorderColor Cyan1
        $cyanHeader = $script:TableLines[0]

        $orangeHeader.Contains($palette.Peach) | Should -BeTrue
        $cyanHeader.Contains($palette.Cyan) | Should -BeTrue
    }
}
