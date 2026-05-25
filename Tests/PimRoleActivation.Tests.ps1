#Requires -Modules Pester

BeforeAll {
    . "$PSScriptRoot/TestBootstrap.ps1"
    . $InTUITestBootstrap
}

Describe 'PIM Role Activation Helpers' {
    BeforeEach {
        $script:Connected = $true
        $script:LastGraphError = $null
        $script:LogFilePath = $null
        $script:TenantId = 'tenant-id'
        $script:CloudEnvironment = 'Global'
        $script:UseDeviceCode = $false
        $script:UseBrowserAuth = $false
    }

    It 'Should return PIM connection scopes without duplicates' {
        $scopes = Get-InTUIPimConnectionScopes

        $scopes | Should -Contain 'RoleEligibilitySchedule.Read.Directory'
        $scopes | Should -Contain 'RoleAssignmentSchedule.ReadWrite.Directory'
        $scopes | Should -Contain 'RoleManagement.Read.Directory'
        $scopes.Count | Should -Be (($scopes | Select-Object -Unique).Count)
    }

    It 'Should return explicit PIM permission scopes' {
        $scopes = Get-InTUIPimPermissionScopes

        $scopes | Should -Be @(
            'RoleEligibilitySchedule.Read.Directory',
            'RoleAssignmentSchedule.ReadWrite.Directory',
            'RoleManagement.Read.Directory'
        )
    }

    It 'Should convert integer hours to Graph duration format' {
        ConvertTo-InTUIPimDuration -Hours 2 | Should -Be 'PT2H'
    }

    It 'Should require a non-empty reason' {
        Test-InTUIPimReason -Reason '  ' | Should -BeFalse
        Test-InTUIPimReason -Reason 'INC12345' | Should -BeTrue
    }

    It 'Should redact long reason text for local logs' {
        $reason = 'INC12345 investigating privileged access for endpoint incident'

        $redacted = ConvertTo-InTUIPimRedactedReason -Reason $reason -PrefixLength 10

        $redacted | Should -Be 'INC12345 i... [redacted]'
    }

    It 'Should build a stable role key from role definition and scope' {
        $role = [pscustomobject]@{
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/administrativeUnits/au-1'
            AppScopeId       = $null
        }

        Get-InTUIPimRoleKey -Role $role | Should -Be 'role-1|/administrativeUnits/au-1|'
    }

    It 'Should display tenant scope for empty or root directory scopes' {
        Get-InTUIPimScopeLabel -DirectoryScopeId '/' | Should -Be 'Tenant'
        Get-InTUIPimScopeLabel -DirectoryScopeId '' | Should -Be 'Tenant'
    }

    It 'Should parse eligible role schedule instances into role items' {
        $schedule = [pscustomobject]@{
            id               = 'eligibility-1'
            principalId      = 'user-1'
            roleDefinitionId = 'role-1'
            directoryScopeId = '/'
            appScopeId       = $null
            roleDefinition   = [pscustomobject]@{ displayName = 'Global Reader' }
        }

        $role = ConvertTo-InTUIPimRoleItem -Schedule $schedule

        $role.DisplayName | Should -Be 'Global Reader'
        $role.PrincipalId | Should -Be 'user-1'
        $role.RoleDefinitionId | Should -Be 'role-1'
        $role.DirectoryScopeId | Should -Be '/'
    }

    It 'Should parse PascalCase PIM schedule objects into role items' {
        $schedule = [pscustomobject]@{
            Id               = 'eligibility-1'
            PrincipalId      = 'user-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
            AppScopeId       = $null
            RoleDefinition   = [pscustomobject]@{ DisplayName = 'Global Reader' }
        }

        $role = ConvertTo-InTUIPimRoleItem -Schedule $schedule

        $role.DisplayName | Should -Be 'Global Reader'
        $role.PrincipalId | Should -Be 'user-1'
        $role.RoleDefinitionId | Should -Be 'role-1'
        $role.DirectoryScopeId | Should -Be '/'
    }

    It 'Should parse dictionary-shaped PIM schedule rows into role items' {
        $schedule = @{
            id               = 'eligibility-1'
            principalId      = 'user-1'
            roleDefinitionId = 'role-1'
            directoryScopeId = '/'
            appScopeId       = $null
            roleDefinition   = @{ displayName = 'Global Reader' }
        }

        $role = ConvertTo-InTUIPimRoleItem -Schedule $schedule

        $role.DisplayName | Should -Be 'Global Reader'
        $role.PrincipalId | Should -Be 'user-1'
        $role.RoleDefinitionId | Should -Be 'role-1'
        $role.DirectoryScopeId | Should -Be '/'
    }

    It 'Should resolve dictionary-shaped role definition names' {
        $roles = @(
            [pscustomobject]@{
                DisplayName      = 'role-1'
                RoleDefinitionId = 'role-1'
            }
        )
        Mock Invoke-InTUIGraphRequest {
            return @(
                @{
                    id          = 'role-1'
                    displayName = 'Global Reader'
                }
            )
        } -ParameterFilter { $Uri -like '*roleDefinitions*' }

        $result = Set-InTUIPimRoleDisplayName -Roles $roles

        $result[0].DisplayName | Should -Be 'Global Reader'
    }

    It 'Should parse PIM schedule values from AdditionalProperties' {
        $schedule = [pscustomobject]@{
            AdditionalProperties = @{
                id               = 'eligibility-1'
                principalId      = 'user-1'
                roleDefinitionId = 'role-1'
                directoryScopeId = '/'
                roleDefinition   = @{ displayName = 'Global Reader' }
            }
        }

        $role = ConvertTo-InTUIPimRoleItem -Schedule $schedule

        $role.DisplayName | Should -Be 'Global Reader'
        $role.PrincipalId | Should -Be 'user-1'
        $role.RoleDefinitionId | Should -Be 'role-1'
        $role.DirectoryScopeId | Should -Be '/'
    }

    It 'Should normalize raw PIM item collections through JSON when direct conversion fails' {
        $items = @(
            [pscustomobject]@{
                AdditionalProperties = @{
                    id               = 'eligibility-1'
                    principalId      = 'user-1'
                    roleDefinitionId = 'role-1'
                    directoryScopeId = '/'
                    roleDefinition   = @{ displayName = 'Global Reader' }
                }
            }
        )

        $roles = ConvertTo-InTUIPimRoleCollection -Items $items -Source 'Test'

        $roles | Should -HaveCount 1
        $roles[0].DisplayName | Should -Be 'Global Reader'
    }

    It 'Should ignore null PIM schedule items returned by Graph' {
        Mock Invoke-InTUIGraphRequest {
            return @(
                $null,
                [pscustomobject]@{
                    id               = 'eligibility-1'
                    principalId      = 'user-1'
                    roleDefinitionId = 'role-1'
                    directoryScopeId = '/'
                    roleDefinition   = [pscustomobject]@{ displayName = 'Global Reader' }
                }
            )
        }

        $roles = Get-InTUIPimEligibleDirectoryRole

        $roles | Should -HaveCount 1
        $roles[0].DisplayName | Should -Be 'Global Reader'
    }

    It 'Should ignore PIM schedule items missing activation identifiers' {
        Mock Invoke-InTUIGraphRequest {
            return @(
                [pscustomobject]@{
                    id               = 'missing-principal'
                    roleDefinitionId = 'role-1'
                    directoryScopeId = '/'
                },
                [pscustomobject]@{
                    id          = 'missing-role'
                    principalId = 'user-1'
                }
            )
        }

        Get-InTUIPimEligibleDirectoryRole | Should -BeNullOrEmpty
    }

    It 'Should bypass cache when loading PIM eligible roles' {
        Mock Invoke-InTUIGraphRequest {
            return @(
                [pscustomobject]@{
                    id               = 'eligibility-1'
                    principalId      = 'user-1'
                    roleDefinitionId = 'role-1'
                    directoryScopeId = '/'
                    roleDefinition   = [pscustomobject]@{ displayName = 'Global Reader' }
                }
            )
        } -ParameterFilter {
            $Uri -like '*roleEligibilityScheduleInstances*' -and $Beta -and $All -and $NoCache
        }

        $roles = Get-InTUIPimEligibleDirectoryRole

        $roles | Should -HaveCount 1

        Should -Invoke Invoke-InTUIGraphRequest -Times 1 -Exactly -ParameterFilter {
            $Uri -like '*roleEligibilityScheduleInstances*' -and $Beta -and $All -and $NoCache
        }
    }

    It 'Should reconnect with the current session scopes when reauthenticating Graph' {
        $script:UseDeviceCode = $true
        Mock Get-MgContext {
            return [pscustomobject]@{
                Scopes = @('User.Read.All', 'RoleManagement.Read.Directory', 'User.Read.All')
            }
        }
        Mock Disconnect-MgGraph {}
        Mock Connect-InTUIGraph { return $true }

        $result = Reconnect-InTUIGraph

        $result | Should -BeTrue
        Should -Invoke Disconnect-MgGraph -Times 1 -Exactly
        Should -Invoke Connect-InTUIGraph -Times 1 -Exactly -ParameterFilter {
            $TenantId -eq 'tenant-id' -and
            $Environment -eq 'Global' -and
            $UseDeviceCode -and
            @($Scopes).Count -eq 2 -and
            $Scopes -contains 'User.Read.All' -and
            $Scopes -contains 'RoleManagement.Read.Directory'
        }
    }

    It 'Should preserve baseline action scopes during post-role-change refresh' {
        $scopes = Get-InTUIPimPostRoleChangeRefreshScopes

        $scopes | Should -Contain 'DeviceManagementManagedDevices.ReadWrite.All'
        $scopes | Should -Contain 'DeviceManagementManagedDevices.PrivilegedOperations.All'
        $scopes | Should -Contain 'DeviceManagementApps.ReadWrite.All'
        $scopes | Should -Contain 'DeviceManagementConfiguration.Read.All'
        $scopes | Should -Contain 'RoleEligibilitySchedule.Read.Directory'
        $scopes | Should -Contain 'RoleAssignmentSchedule.ReadWrite.Directory'
        $scopes | Should -Contain 'RoleManagement.Read.Directory'
        $scopes | Should -Contain 'User.Read.All'
        $scopes | Should -Not -Contain 'Synthetic.Scope.1'
        $scopes.Count | Should -Be (($scopes | Select-Object -Unique).Count)
    }

    It 'Should reuse PIM connection scopes for post-role-change refresh' {
        Get-InTUIPimPostRoleChangeRefreshScopes | Should -Be (Get-InTUIPimConnectionScopes)
    }

    It 'Should request baseline and PIM scopes when reconnecting for PIM permissions' {
        $script:TenantId = 'tenant-id'
        $script:CloudEnvironment = 'Global'
        $script:UseDeviceCode = $false
        $script:UseBrowserAuth = $true
        Mock Reconnect-InTUIGraph { return $true }

        Connect-InTUIPimPermissions

        Should -Invoke Reconnect-InTUIGraph -Times 1 -Exactly -ParameterFilter {
            $TenantId -eq 'tenant-id' -and
            $Environment -eq 'Global' -and
            $UseBrowserAuth -and
            @($Scopes).Count -eq (Get-InTUIPimConnectionScopes).Count -and
            $Scopes -contains 'DeviceManagementManagedDevices.ReadWrite.All' -and
            $Scopes -contains 'DeviceManagementManagedDevices.PrivilegedOperations.All' -and
            $Scopes -contains 'RoleEligibilitySchedule.Read.Directory' -and
            $Scopes -contains 'RoleAssignmentSchedule.ReadWrite.Directory' -and
            $Scopes -contains 'RoleManagement.Read.Directory'
        }
    }

    It 'Should skip post-role-change reauth when no roles completed the requested status' {
        Mock Show-InTUILoading { throw 'reauth should not run' }

        $result = Complete-InTUIPimRoleChangeReauth -CompletedStatus Activated -Results @(
            [pscustomobject]@{ RoleName = 'Global Reader'; Status = 'PendingApproval' }
        )

        $result | Should -BeFalse
    }

    It 'Should reauthenticate after successful PIM activation' {
        $script:UseBrowserAuth = $true
        Mock Get-MgContext { throw 'current context scopes should not be read for PIM reauth' }
        Mock Show-InTUILoading {
            & $ScriptBlock
        } -ParameterFilter {
            $Title -eq '[red]Refreshing Graph token after PIM activation...[/]'
        }
        Mock Reconnect-InTUIGraph { return $true }
        Mock Show-InTUIInfo {}

        $result = Complete-InTUIPimRoleChangeReauth -CompletedStatus Activated -Results @(
            [pscustomobject]@{ RoleName = 'Global Reader'; Status = 'Activated' }
            [pscustomobject]@{ RoleName = 'Intune Administrator'; Status = 'PendingApproval' }
        )

        $result | Should -BeTrue
        Should -Invoke Reconnect-InTUIGraph -Times 1 -Exactly -ParameterFilter {
            $UseDeviceCode -eq $false -and
            $UseBrowserAuth -and
            $BrowserSuccessPurpose -eq 'PimActivation' -and
            @($Scopes).Count -eq (Get-InTUIPimPostRoleChangeRefreshScopes).Count -and
            $Scopes -contains 'User.Read.All' -and
            $Scopes -contains 'RoleManagement.Read.Directory' -and
            $Scopes -contains 'RoleAssignmentSchedule.ReadWrite.Directory' -and
            $Scopes -contains 'DeviceManagementManagedDevices.ReadWrite.All' -and
            $Scopes -contains 'DeviceManagementManagedDevices.PrivilegedOperations.All' -and
            $Scopes -contains 'DeviceManagementConfiguration.Read.All' -and
            $Scopes -contains 'DeviceManagementApps.ReadWrite.All'
        }
    }

    It 'Should reauthenticate after successful PIM deactivation' {
        $script:UseBrowserAuth = $true
        Mock Get-MgContext { throw 'current context scopes should not be read for PIM reauth' }
        Mock Show-InTUILoading {
            & $ScriptBlock
        } -ParameterFilter {
            $Title -eq '[red]Refreshing Graph token after PIM deactivation...[/]'
        }
        Mock Reconnect-InTUIGraph { return $true }
        Mock Show-InTUIInfo {}

        $result = Complete-InTUIPimRoleChangeReauth -CompletedStatus Deactivated -Results @(
            [pscustomobject]@{ RoleName = 'Global Reader'; Status = 'Deactivated' }
            [pscustomobject]@{ RoleName = 'Intune Administrator'; Status = 'Failed' }
        )

        $result | Should -BeTrue
        Should -Invoke Reconnect-InTUIGraph -Times 1 -Exactly -ParameterFilter {
            $UseDeviceCode -eq $false -and
            $UseBrowserAuth -and
            $BrowserSuccessPurpose -eq 'PimDeactivation' -and
            @($Scopes).Count -eq (Get-InTUIPimPostRoleChangeRefreshScopes).Count -and
            $Scopes -contains 'User.Read.All' -and
            $Scopes -contains 'RoleManagement.Read.Directory' -and
            $Scopes -contains 'DeviceManagementManagedDevices.ReadWrite.All'
        }
    }

    It 'Should use the branded browser page for PIM deactivation when no explicit auth mode is set' {
        $script:UseBrowserAuth = $false
        $script:UseDeviceCode = $false
        Mock Get-MgContext { throw 'current context scopes should not be read for PIM reauth' }
        Mock Show-InTUILoading {
            & $ScriptBlock
        }
        Mock Reconnect-InTUIGraph { return $true }
        Mock Show-InTUIInfo {}

        $result = Complete-InTUIPimRoleChangeReauth -CompletedStatus Deactivated -Results @(
            [pscustomobject]@{ RoleName = 'User Administrator'; Status = 'Deactivated' }
        )

        $result | Should -BeTrue
        Should -Invoke Reconnect-InTUIGraph -Times 1 -Exactly -ParameterFilter {
            $UseBrowserAuth -and
            -not $UseDeviceCode -and
            $BrowserSuccessPurpose -eq 'PimDeactivation'
        }
    }

    It 'Should preserve device code mode during PIM role-change reauth' {
        $script:UseBrowserAuth = $false
        $script:UseDeviceCode = $true
        Mock Get-MgContext { throw 'current context scopes should not be read for PIM reauth' }
        Mock Show-InTUILoading {
            & $ScriptBlock
        }
        Mock Reconnect-InTUIGraph { return $true }
        Mock Show-InTUIInfo {}

        $result = Complete-InTUIPimRoleChangeReauth -CompletedStatus Activated -Results @(
            [pscustomobject]@{ RoleName = 'Intune Administrator'; Status = 'Activated' }
        )

        $result | Should -BeTrue
        Should -Invoke Reconnect-InTUIGraph -Times 1 -Exactly -ParameterFilter {
            $UseDeviceCode -and
            -not $UseBrowserAuth
        }
    }

    It 'Should reload PIM data after reconnect succeeds' {
        $script:PimLoadCount = 0
        Mock Show-InTUIPimPermissionWarning {}
        Mock Show-InTUIConfirm { return $true }
        Mock Connect-InTUIPimPermissions { return $true }
        Mock Show-InTUIPimScreen {}

        $data = Invoke-InTUIPimDataLoadWithReconnect -BreadcrumbPath @('Home', 'Security') -LoadData {
            $script:PimLoadCount++
            if ($script:PimLoadCount -eq 1) {
                return @{ PermissionError = $true; Active = @() }
            }

            return @{ PermissionError = $false; Active = @('role') }
        }

        $data.PermissionError | Should -BeFalse
        $data.Active | Should -Contain 'role'
        $script:PimLoadCount | Should -Be 2
        Should -Invoke Show-InTUIPimPermissionWarning -Times 1 -Exactly
        Should -Invoke Show-InTUIConfirm -Times 1 -Exactly
        Should -Invoke Connect-InTUIPimPermissions -Times 1 -Exactly
        Should -Invoke Show-InTUIPimScreen -Times 1 -Exactly -ParameterFilter {
            $BreadcrumbPath[0] -eq 'Home' -and $BreadcrumbPath[1] -eq 'Security'
        }
    }

    It 'Should stop PIM data loading when reconnect is declined' {
        $script:PimLoadCount = 0
        Mock Show-InTUIPimPermissionWarning {}
        Mock Show-InTUIConfirm { return $false }
        Mock Read-InTUIKey {}
        Mock Connect-InTUIPimPermissions { throw 'reconnect should not run' }
        Mock Show-InTUIPimScreen { throw 'screen redraw should not run' }

        $data = Invoke-InTUIPimDataLoadWithReconnect -BreadcrumbPath @('Home', 'Security') -LoadData {
            $script:PimLoadCount++
            return @{ PermissionError = $true; Active = @() }
        }

        $data | Should -BeNullOrEmpty
        $script:PimLoadCount | Should -Be 1
        Should -Invoke Show-InTUIPimPermissionWarning -Times 1 -Exactly
        Should -Invoke Show-InTUIConfirm -Times 1 -Exactly
        Should -Invoke Read-InTUIKey -Times 1 -Exactly
    }

    It 'Should stop PIM data loading when reconnect fails' {
        $script:PimLoadCount = 0
        Mock Show-InTUIPimPermissionWarning {}
        Mock Show-InTUIConfirm { return $true }
        Mock Connect-InTUIPimPermissions { return $false }
        Mock Show-InTUIError {}
        Mock Read-InTUIKey {}
        Mock Show-InTUIPimScreen { throw 'screen redraw should not run' }

        $data = Invoke-InTUIPimDataLoadWithReconnect -BreadcrumbPath @('Home', 'Security') -LoadData {
            $script:PimLoadCount++
            return @{ PermissionError = $true; Active = @() }
        }

        $data | Should -BeNullOrEmpty
        $script:PimLoadCount | Should -Be 1
        Should -Invoke Connect-InTUIPimPermissions -Times 1 -Exactly
        Should -Invoke Show-InTUIError -Times 1 -Exactly -ParameterFilter {
            $Message -eq 'Reconnect with PIM permissions failed.'
        }
        Should -Invoke Read-InTUIKey -Times 1 -Exactly
    }

    It 'Should treat paged PIM dictionary rows as rows, not Graph envelopes' {
        Mock Invoke-InTUIGraphRequest {
            return @(
                @{
                    id               = 'eligibility-1'
                    principalId      = 'user-1'
                    roleDefinitionId = 'role-1'
                    directoryScopeId = '/'
                    roleDefinition   = @{ displayName = 'Global Reader' }
                },
                @{
                    id               = 'eligibility-2'
                    principalId      = 'user-1'
                    roleDefinitionId = 'role-2'
                    directoryScopeId = '/'
                    roleDefinition   = @{ displayName = 'Intune Administrator' }
                }
            )
        } -ParameterFilter {
            $Uri -like '*roleEligibilityScheduleInstances*' -and $All
        }

        $roles = Get-InTUIPimEligibleDirectoryRole

        $roles | Should -HaveCount 2
        $roles.DisplayName | Should -Contain 'Global Reader'
        $roles.DisplayName | Should -Contain 'Intune Administrator'
    }

    It 'Should fall back to role eligibility schedules when schedule instances do not convert' {
        Mock Invoke-InTUIGraphRequest {
            return @(
                [pscustomobject]@{
                    id               = 'missing-principal'
                    roleDefinitionId = 'role-1'
                    directoryScopeId = '/'
                }
            )
        } -ParameterFilter { $Uri -like '*roleEligibilityScheduleInstances*' }
        Mock Invoke-InTUIGraphRequest {
            return @(
                [pscustomobject]@{
                    id               = 'schedule-1'
                    principalId      = 'user-1'
                    roleDefinitionId = 'role-1'
                    directoryScopeId = '/'
                    memberType       = 'Direct'
                    status           = 'Provisioned'
                }
            )
        } -ParameterFilter { $Uri -like '*roleEligibilitySchedules*' }
        Mock Invoke-InTUIGraphRequest {
            return @(
                [pscustomobject]@{
                    id          = 'role-1'
                    displayName = 'Global Reader'
                }
            )
        } -ParameterFilter { $Uri -like '*roleDefinitions*' }

        $roles = Get-InTUIPimEligibleDirectoryRole

        $roles | Should -HaveCount 1
        $roles[0].DisplayName | Should -Be 'Global Reader'
        $roles[0].PrincipalId | Should -Be 'user-1'
    }

    It 'Should bypass cache when loading PIM active roles' {
        Mock Invoke-InTUIGraphRequest { return @() } -ParameterFilter {
            $Uri -like '*roleAssignmentScheduleInstances*' -and $Beta -and $All -and $NoCache
        }

        Get-InTUIPimActiveDirectoryRole | Should -BeNullOrEmpty

        Should -Invoke Invoke-InTUIGraphRequest -Times 1 -Exactly -ParameterFilter {
            $Uri -like '*roleAssignmentScheduleInstances*' -and $Beta -and $All -and $NoCache
        }
    }

    It 'Should keep eligible roles visible and label active assignments in activation choices' {
        $eligible = @(
            [pscustomobject]@{ DisplayName = 'Global Administrator'; RoleDefinitionId = 'role-1'; DirectoryScopeId = '/'; AppScopeId = $null },
            [pscustomobject]@{ DisplayName = 'Intune Administrator'; RoleDefinitionId = 'role-2'; DirectoryScopeId = '/'; AppScopeId = $null },
            [pscustomobject]@{ DisplayName = 'User Administrator'; RoleDefinitionId = 'role-3'; DirectoryScopeId = '/'; AppScopeId = $null },
            [pscustomobject]@{ DisplayName = 'Global Reader'; RoleDefinitionId = 'role-4'; DirectoryScopeId = '/'; AppScopeId = $null }
        )
        $active = @(
            [pscustomobject]@{ DisplayName = 'Global Administrator'; RoleDefinitionId = 'role-1'; DirectoryScopeId = '/'; AppScopeId = $null }
        )

        $choices = @(Get-InTUIPimActivationRoleChoices -EligibleRoles $eligible -ActiveRoles $active)

        $choices | Should -HaveCount 4
        $choices[0] | Should -Be '[white]Global Administrator[/] [green]| Active[/] [grey]| Scope: Tenant[/]'
        $choices[1] | Should -Be '[white]Intune Administrator[/] [grey]| Scope: Tenant[/]'
        $choices[2] | Should -Be '[white]User Administrator[/] [grey]| Scope: Tenant[/]'
        $choices[3] | Should -Be '[white]Global Reader[/] [grey]| Scope: Tenant[/]'
    }

    It 'Should split already-active roles out of activation plans' {
        $roles = @(
            [pscustomobject]@{ DisplayName = 'Global Administrator'; RoleDefinitionId = 'role-1'; DirectoryScopeId = '/'; AppScopeId = $null },
            [pscustomobject]@{ DisplayName = 'Global Reader'; RoleDefinitionId = 'role-2'; DirectoryScopeId = '/'; AppScopeId = $null }
        )
        $active = @(
            [pscustomobject]@{ DisplayName = 'Global Administrator'; RoleDefinitionId = 'role-1'; DirectoryScopeId = '/'; AppScopeId = $null }
        )

        $plan = New-InTUIPimActivationPlan -Roles $roles -ActiveRoles $active

        $plan.AllowedRoles | Should -HaveCount 1
        $plan.AllowedRoles[0].DisplayName | Should -Be 'Global Reader'
        $plan.BlockedResults | Should -HaveCount 1
        $plan.BlockedResults[0].RoleName | Should -Be 'Global Administrator'
        $plan.BlockedResults[0].Status | Should -Be 'Blocked'
        $plan.BlockedResults[0].Error | Should -Match 'already active'
    }

    It 'Should label active roles in the activation picker' {
        $role = [pscustomobject]@{
            DisplayName      = 'Global Reader'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
            AppScopeId       = $null
        }
        $activeRoleKeys = @{}
        $activeRoleKeys[(Get-InTUIPimRoleKey -Role $role)] = $true

        $label = Get-InTUIPimRoleChoiceLabel -Role $role -ActiveRoleKeys $activeRoleKeys

        $label | Should -Be '[white]Global Reader[/] [green]| Active[/] [grey]| Scope: Tenant[/]'
    }

    It 'Should omit the active label for inactive roles in the activation picker' {
        $role = [pscustomobject]@{
            DisplayName      = 'User Administrator'
            RoleDefinitionId = 'role-2'
            DirectoryScopeId = '/'
            AppScopeId       = $null
        }

        $label = Get-InTUIPimRoleChoiceLabel -Role $role

        $label | Should -Be '[white]User Administrator[/] [grey]| Scope: Tenant[/]'
    }

    It 'Should summarize active roles for the activation view' {
        $roles = @(
            [pscustomobject]@{ DisplayName = 'Intune Administrator'; DirectoryScopeId = '/'; AppScopeId = $null; RoleDefinitionId = 'role-2' },
            [pscustomobject]@{ DisplayName = 'Global Reader'; DirectoryScopeId = '/'; AppScopeId = $null; RoleDefinitionId = 'role-1' }
        )

        $summary = Get-InTUIPimActiveRoleSummary -Roles $roles

        $summary | Should -Be "[grey]Active now:[/]`n  [green]Global Reader[/] [grey](Tenant)[/]`n  [green]Intune Administrator[/] [grey](Tenant)[/]"
    }

    It 'Should include expiry details for active roles that have an end time' {
        $roles = @(
            [pscustomobject]@{
                DisplayName      = 'Global Reader'
                DirectoryScopeId = '/'
                AppScopeId       = $null
                RoleDefinitionId = 'role-1'
                EndDateTime      = [DateTime]::UtcNow.AddHours(2).ToString('o')
            }
        )

        $summary = Get-InTUIPimActiveRoleSummary -Roles $roles

        $summary | Should -Match "^\[grey\]Active now:\[/\]\r?\n  \[green\]Global Reader\[/\] \[grey\]\(Tenant \| Expires: "
        $summary | Should -Match 'left\)\)\[/\]$'
    }

    It 'Should show none when there are no active roles to summarize' {
        $summary = Get-InTUIPimActiveRoleSummary

        $summary | Should -Be '[grey]Active now:[/] [grey]None[/]'
    }

    It 'Should build selfActivate request body preserving directory scope' {
        $role = [pscustomobject]@{
            Id               = 'assignment-1'
            PrincipalId      = 'user-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/administrativeUnits/au-1'
            AppScopeId       = $null
        }
        $start = [datetime]'2026-05-17T20:00:00Z'

        $body = New-InTUIPimActivationRequestBody -Role $role -Hours 3 -Reason 'INC12345' -StartDateTime $start

        $body.action | Should -Be 'selfActivate'
        $body.principalId | Should -Be 'user-1'
        $body.roleDefinitionId | Should -Be 'role-1'
        $body.directoryScopeId | Should -Be '/administrativeUnits/au-1'
        $body.justification | Should -Be 'INC12345'
        $body.scheduleInfo.expiration.type | Should -Be 'afterDuration'
        $body.scheduleInfo.expiration.duration | Should -Be 'PT3H'
    }

    It 'Should throw when building an activation body with an empty reason' {
        $role = [pscustomobject]@{
            PrincipalId      = 'user-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
        }

        { New-InTUIPimActivationRequestBody -Role $role -Hours 1 -Reason ' ' } | Should -Throw
    }

    It 'Should throw when building an activation body without a principal id' {
        $role = [pscustomobject]@{
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
        }

        { New-InTUIPimActivationRequestBody -Role $role -Hours 1 -Reason 'INC12345' } | Should -Throw
    }

    It 'Should throw when building an activation body without a role definition id' {
        $role = [pscustomobject]@{
            PrincipalId      = 'user-1'
            DirectoryScopeId = '/'
        }

        { New-InTUIPimActivationRequestBody -Role $role -Hours 1 -Reason 'INC12345' } | Should -Throw
    }

    It 'Should build selfDeactivate request body preserving directory scope' {
        $role = [pscustomobject]@{
            Id               = 'assignment-1'
            PrincipalId      = 'user-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/administrativeUnits/au-1'
            AppScopeId       = $null
        }

        $body = New-InTUIPimDeactivationRequestBody -Role $role -Reason 'Done'

        $body.action | Should -Be 'selfDeactivate'
        $body.principalId | Should -Be 'user-1'
        $body.roleDefinitionId | Should -Be 'role-1'
        $body.directoryScopeId | Should -Be '/administrativeUnits/au-1'
        $body.targetScheduleId | Should -Be 'assignment-1'
        $body.justification | Should -Be 'Done'
        $body.ContainsKey('scheduleInfo') | Should -BeFalse
    }

    It 'Should allow selfDeactivate request body without a reason' {
        $role = [pscustomobject]@{
            Id               = 'assignment-1'
            PrincipalId      = 'user-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
        }

        $body = New-InTUIPimDeactivationRequestBody -Role $role -Reason ' '

        $body.action | Should -Be 'selfDeactivate'
        $body.ContainsKey('justification') | Should -BeFalse
    }

    It 'Should detect roles activated less than five minutes ago' {
        $now = [datetime]'2026-05-25T12:00:00Z'
        $role = [pscustomobject]@{
            DisplayName   = 'Global Administrator'
            StartDateTime = $now.AddMinutes(-3).ToString('o')
        }

        Test-InTUIPimRoleCanDeactivate -Role $role -Now $now | Should -BeFalse
        Get-InTUIPimDeactivationMinimumAgeMessage -Role $role -Now $now | Should -Match 'less than 5 minutes'
    }

    It 'Should derive deactivation minimum age messages from the configured threshold' {
        $now = [datetime]'2026-05-25T12:00:00Z'
        $role = [pscustomobject]@{
            DisplayName   = 'Global Administrator'
            StartDateTime = $now.AddMinutes(-3).ToString('o')
        }

        $message = Get-InTUIPimDeactivationMinimumAgeMessage -Role $role -Now $now -MinimumAge ([timespan]::FromMinutes(10))

        $message | Should -Match 'less than 10 minute'
        $message | Should -Match 'Wait about 7 minute'
    }

    It 'Should allow roles activated at least five minutes ago' {
        $now = [datetime]'2026-05-25T12:00:00Z'
        $role = [pscustomobject]@{
            DisplayName   = 'Global Administrator'
            StartDateTime = $now.AddMinutes(-5).ToString('o')
        }

        Test-InTUIPimRoleCanDeactivate -Role $role -Now $now | Should -BeTrue
        Get-InTUIPimDeactivationMinimumAgeMessage -Role $role -Now $now | Should -BeNullOrEmpty
    }

    It 'Should throw when building a deactivation body without a principal id' {
        $role = [pscustomobject]@{
            Id               = 'assignment-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
        }

        { New-InTUIPimDeactivationRequestBody -Role $role } | Should -Throw
    }

    It 'Should throw when building a deactivation body without an active assignment id' {
        $role = [pscustomobject]@{
            PrincipalId      = 'user-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
        }

        { New-InTUIPimDeactivationRequestBody -Role $role } | Should -Throw
    }

    It 'Should require an activation duration before submitting activation requests' {
        $role = [pscustomobject]@{
            Id               = 'assignment-1'
            DisplayName      = 'Global Reader'
            PrincipalId      = 'user-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
            AppScopeId       = $null
        }

        { Invoke-InTUIPimRoleActivation -Roles @($role) -Reason 'INC12345 investigating a device' } |
            Should -Throw '*Activation duration is required*'
    }

    It 'Should reject activation durations over 24 hours before submitting activation requests' {
        $role = [pscustomobject]@{
            Id               = 'assignment-1'
            DisplayName      = 'Global Reader'
            PrincipalId      = 'user-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
            AppScopeId       = $null
        }

        { Invoke-InTUIPimRoleActivation -Roles @($role) -Hours 25 -Reason 'INC12345 investigating a device' } |
            Should -Throw '*Activation duration cannot exceed 24 hours*'
    }

    It 'Should continue activating remaining roles after one failure' {
        $roles = @(
            [pscustomobject]@{ Id = 'assignment-1'; DisplayName = 'Global Reader'; PrincipalId = 'user-1'; RoleDefinitionId = 'role-1'; DirectoryScopeId = '/'; AppScopeId = $null },
            [pscustomobject]@{ Id = 'assignment-2'; DisplayName = 'Security Reader'; PrincipalId = 'user-1'; RoleDefinitionId = 'role-2'; DirectoryScopeId = '/'; AppScopeId = $null }
        )
        $callCount = 0
        Mock Invoke-InTUIGraphRequest {
            $script:LastGraphError = [pscustomobject]@{ Message = 'Denied by policy' }
            return $null
        } -ParameterFilter { $Body.roleDefinitionId -eq 'role-1' }
        Mock Invoke-InTUIGraphRequest {
            $callCount++
            return [pscustomobject]@{ id = 'request-2'; status = 'Granted' }
        } -ParameterFilter { $Body.roleDefinitionId -eq 'role-2' }

        $results = Invoke-InTUIPimRoleActivation -Roles $roles -Hours 1 -Reason 'INC12345 investigating a device'

        $results | Should -HaveCount 2
        $results[0].Status | Should -Be 'Failed'
        $results[0].Error | Should -Be 'Denied by policy'
        $results[1].Status | Should -Be 'Granted'
        $results[1].RequestId | Should -Be 'request-2'
    }

    It 'Should not submit activation requests for roles already active in the activation plan' {
        $roles = @(
            [pscustomobject]@{ Id = 'assignment-1'; DisplayName = 'Global Administrator'; PrincipalId = 'user-1'; RoleDefinitionId = 'role-1'; DirectoryScopeId = '/'; AppScopeId = $null },
            [pscustomobject]@{ Id = 'assignment-2'; DisplayName = 'Global Reader'; PrincipalId = 'user-1'; RoleDefinitionId = 'role-2'; DirectoryScopeId = '/'; AppScopeId = $null }
        )
        $plan = New-InTUIPimActivationPlan -Roles $roles -ActiveRoles @($roles[0])
        Mock Invoke-InTUIGraphRequest {
            return [pscustomobject]@{ id = 'request-2'; status = 'Granted' }
        } -ParameterFilter { $Body.roleDefinitionId -eq 'role-2' }

        $results = Invoke-InTUIPimRoleActivation -Plan $plan -Hours 1 -Reason 'INC12345 investigating a device'

        $results | Should -HaveCount 2
        $results[0].RoleName | Should -Be 'Global Administrator'
        $results[0].Status | Should -Be 'Blocked'
        $results[1].RoleName | Should -Be 'Global Reader'
        $results[1].Status | Should -Be 'Granted'
        Should -Invoke Invoke-InTUIGraphRequest -Times 1 -Exactly
        Should -Invoke Invoke-InTUIGraphRequest -Times 0 -Exactly -ParameterFilter { $Body.roleDefinitionId -eq 'role-1' }
    }

    It 'Should not log full reason text when activating roles' {
        $testLogDir = Join-Path $TestDrive "logs_$(Get-Random)"
        New-Item -Path $testLogDir -ItemType Directory -Force | Out-Null
        Initialize-InTUILog -LogDirectory $testLogDir
        $role = [pscustomobject]@{
            DisplayName      = 'Global Reader'
            PrincipalId      = 'user-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
            AppScopeId       = $null
        }
        Mock Invoke-InTUIGraphRequest {
            return [pscustomobject]@{ id = 'request-1'; status = 'Granted' }
        }

        Invoke-InTUIPimRoleActivation -Roles @($role) -Hours 1 -Reason 'INC12345 investigating highly sensitive customer issue'

        $content = Get-Content $script:LogFilePath -Raw
        $content | Should -Not -Match 'highly sensitive customer issue'
        $content | Should -Match 'redacted'
    }

    It 'Should continue deactivating remaining roles after one failure' {
        $roles = @(
            [pscustomobject]@{ Id = 'assignment-1'; DisplayName = 'Global Reader'; PrincipalId = 'user-1'; RoleDefinitionId = 'role-1'; DirectoryScopeId = '/'; AppScopeId = $null },
            [pscustomobject]@{ Id = 'assignment-2'; DisplayName = 'Security Reader'; PrincipalId = 'user-1'; RoleDefinitionId = 'role-2'; DirectoryScopeId = '/'; AppScopeId = $null }
        )
        Mock Invoke-InTUIGraphRequest {
            $script:LastGraphError = [pscustomobject]@{ Message = 'Denied by policy' }
            return $null
        } -ParameterFilter { $Body.roleDefinitionId -eq 'role-1' }
        Mock Invoke-InTUIGraphRequest {
            return [pscustomobject]@{ id = 'request-2'; status = 'Provisioned' }
        } -ParameterFilter { $Body.roleDefinitionId -eq 'role-2' }

        $results = Invoke-InTUIPimRoleDeactivation -Roles $roles -Reason 'Done'

        $results | Should -HaveCount 2
        $results[0].Status | Should -Be 'Failed'
        $results[0].Error | Should -Be 'Denied by policy'
        $results[1].Status | Should -Be 'Provisioned'
        $results[1].RequestId | Should -Be 'request-2'
    }

    It 'Should block deactivation requests for roles activated less than five minutes ago' {
        $role = [pscustomobject]@{
            Id               = 'assignment-1'
            DisplayName      = 'Global Administrator'
            PrincipalId      = 'user-1'
            RoleDefinitionId = 'role-1'
            DirectoryScopeId = '/'
            AppScopeId       = $null
            StartDateTime    = (Get-Date).ToUniversalTime().AddMinutes(-2).ToString('o')
        }
        Mock Invoke-InTUIGraphRequest { throw 'Graph should not be called for too-recent deactivation' }

        $results = Invoke-InTUIPimRoleDeactivation -Roles @($role) -Reason ''

        $results | Should -HaveCount 1
        $results[0].Status | Should -Be 'Blocked'
        $results[0].Error | Should -Match 'less than 5 minutes'
        Should -Invoke Invoke-InTUIGraphRequest -Times 0 -Exactly
    }

    It 'Should mark deactivation results when active role disappears' {
        $result = [pscustomobject]@{
            Role   = [pscustomobject]@{ RoleDefinitionId = 'role-1'; DirectoryScopeId = '/'; AppScopeId = $null }
            Status = 'Provisioned'
        }

        Update-InTUIPimDeactivationResultsFromActiveRoles -Results @($result) -ActiveRoles @()

        $result.Status | Should -Be 'Deactivated'
    }

    It 'Should ignore null active role refresh rows when marking deactivation results' {
        $result = [pscustomobject]@{
            Role   = [pscustomobject]@{ RoleDefinitionId = 'role-1'; DirectoryScopeId = '/'; AppScopeId = $null }
            Status = 'Provisioned'
        }

        Update-InTUIPimDeactivationResultsFromActiveRoles -Results @($result) -ActiveRoles @($null)

        $result.Status | Should -Be 'Deactivated'
    }

    It 'Should ignore malformed active role refresh rows when marking activation results' {
        $result = [pscustomobject]@{
            Role   = [pscustomobject]@{ RoleDefinitionId = 'role-1'; DirectoryScopeId = '/'; AppScopeId = $null }
            Status = 'Granted'
        }

        Update-InTUIPimActivationResultsFromActiveRoles -Results @($result) -ActiveRoles @($null, [pscustomobject]@{ DisplayName = 'Missing role id' })

        $result.Status | Should -Be 'Granted'
    }
}
