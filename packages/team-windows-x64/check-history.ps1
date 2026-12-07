param([int]$AppPid)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
$root = [System.Windows.Automation.AutomationElement]::FromHandle((Get-Process -Id $AppPid).MainWindowHandle)
$scope = [System.Windows.Automation.TreeScope]::Descendants
function Current-Elements {
    $root.FindAll($scope, [System.Windows.Automation.Condition]::TrueCondition)
}
function Wait-Element([scriptblock]$predicate, [string]$description) {
    $until = [DateTime]::UtcNow.AddSeconds(12)
    do {
        foreach ($el in (Current-Elements)) {
            try { if (& $predicate $el) { return $el } } catch [System.Windows.Automation.ElementNotAvailableException] {}
        }
        Start-Sleep -Milliseconds 180
    } while ([DateTime]::UtcNow -lt $until)
    $names = @(foreach ($el in (Current-Elements)) { $el.Current.Name }) -join ' | '
    throw "Missing $description. Visible elements: $names"
}
function Invoke-Element($el) {
    $pattern=$el.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern)
    $pattern.Invoke()
}
$nav = Wait-Element { param($e) $e.Current.Name -eq 'История изменений' -and $e.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button } 'history navigation'
Invoke-Element $nav
$field = Wait-Element { param($e) $e.Current.ControlType -eq [System.Windows.Automation.ControlType]::Edit -and $e.Current.Name -eq 'Поиск по автору, названию и тексту изменений' } 'history search field'
$latest = Wait-Element { param($e) $e.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button -and $e.Current.Name -like '*Second fixture.*' } 'latest event'

function Wait-Closed {
    $until=[DateTime]::UtcNow.AddSeconds(6)
    do {
        $visible=@(foreach ($el in (Current-Elements)) { if ($el.Current.Name -eq 'Название бинда. Стало' -and !$el.Current.IsOffscreen) { $el } })
        if (!$visible.Count) { return }
        Start-Sleep -Milliseconds 120
    } while ([DateTime]::UtcNow -lt $until)
    throw 'Collapsed card still shows its details'
}
$after = Wait-Element { param($e) $e.Current.Name -eq 'Название бинда. Стало' -and !$e.Current.IsOffscreen } 'expanded title comparison'
$note = Wait-Element { param($e) $e.Current.Name -eq 'Добавлена точка в конце названия' } 'punctuation note'
Invoke-Element $latest
Wait-Closed
$latest = Wait-Element { param($e) $e.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button -and $e.Current.Name -like '*Second fixture.*' } 'closed card'
Invoke-Element $latest
$before = Wait-Element { param($e) $e.Current.Name -eq 'Название бинда. Было' -and !$e.Current.IsOffscreen } 'reopened title comparison'
$field.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue('Archived phrase')
$first = Wait-Element { param($e) $e.Current.Name -like '*First fixture*' } 'event matched by its previous title'
$field.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue('no-match-test-841403')
$empty = Wait-Element { param($e) $e.Current.Name -match 'не найден|ничего|не наш|нет.*измен|нет совпад|изменений нет' } 'empty search result'
Write-Output 'Verified real Windows history navigation, newest event, search by prior text and empty results.'
