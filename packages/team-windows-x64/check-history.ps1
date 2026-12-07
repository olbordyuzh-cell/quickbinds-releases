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
$field = Wait-Element { param($e) $e.Current.ControlType -eq [System.Windows.Automation.ControlType]::Edit -and $e.Current.Name -eq 'Поиск по автору, названию, аннотации и тексту изменений' } 'history search field'
$latest = Wait-Element { param($e) $e.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button -and $e.Current.Name -like '*Second fixture.*' } 'latest event'

# Read the same native RichEdit controls that display the before/after content.
# Some Windows builds expose only their adjacent labels through UI Automation.
Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class QuickBindsVisibleText {
    private delegate bool Visit(IntPtr h, IntPtr data);
    [StructLayout(LayoutKind.Sequential)] private struct Rect { public int L,T,R,B; }
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr parent, Visit cb, IntPtr data);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr h, out Rect r);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] private static extern int GetClassName(IntPtr h, StringBuilder text,int size);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] private static extern IntPtr SendMessageTimeout(IntPtr h,uint msg,IntPtr w,StringBuilder text,uint flags,uint ms,out IntPtr result);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h,uint msg,IntPtr w,IntPtr l);
    public static string[] Read(IntPtr parent) {
        var values = new List<string>();
        EnumChildWindows(parent,delegate(IntPtr h, IntPtr _) {
            var name=new StringBuilder(256); GetClassName(h,name,name.Capacity);
            Rect r;
            if (name.ToString().IndexOf("RichEdit",StringComparison.OrdinalIgnoreCase)<0 || !IsWindowVisible(h) ||
                !GetWindowRect(h,out r) || r.R-r.L<40 || r.B-r.T<8) return true;
            var text=new StringBuilder(2048); IntPtr result;
            if (SendMessageTimeout(h,13,new IntPtr(text.Capacity),text,2,1000,out result)!=IntPtr.Zero) values.Add(text.ToString());
            return true;
        },IntPtr.Zero);
        return values.ToArray();
    }
}
'@
function Wait-Comparison([bool]$expanded) {
    $until=[DateTime]::UtcNow.AddSeconds(9)
    do {
        $values=[QuickBindsVisibleText]::Read((Get-Process -Id $AppPid).MainWindowHandle)
        if ($expanded -and $values -contains 'Second fixture' -and $values -contains 'Second fixture.') { return }
        if (!$expanded -and $values -notcontains 'Second fixture' -and $values -notcontains 'Second fixture.') { return }
        Start-Sleep -Milliseconds 150
    } while ([DateTime]::UtcNow -lt $until)
    throw "Unexpected visible comparison (expanded=$expanded): $($values -join ' | ')"
}
Wait-Comparison $true
function Wait-Editor {
    $desktop=[System.Windows.Automation.AutomationElement]::RootElement
    $condition = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty,[int]$AppPid)
    $until=[DateTime]::UtcNow.AddSeconds(10)
    do {
        foreach($win in $desktop.FindAll([System.Windows.Automation.TreeScope]::Children,$condition)) {
            if ($win.Current.Name -eq 'Аннотация к изменению') { return $win }
            $modal = $win.FindFirst($scope,(New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::NameProperty,'Аннотация к изменению')))
            if ($modal) { return $modal }
        }
        Start-Sleep -Milliseconds 120
    } while ([DateTime]::UtcNow -lt $until)
    throw 'Annotation editor missing'
}
function Edit-Note([string]$button, [string]$value, [string]$finish) {
    $open = Wait-Element { param($e) $e.Current.Name -eq $button -and $e.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button } $button
    if (![QuickBindsVisibleText]::PostMessage([IntPtr]$open.Current.NativeWindowHandle,245,[IntPtr]::Zero,[IntPtr]::Zero)) { throw "Failed to open annotation dialog" }
    $editor=Wait-Editor
    $nameProp=[System.Windows.Automation.AutomationElement]::NameProperty
    $text=$editor.FindAll($scope,(New-Object System.Windows.Automation.PropertyCondition($nameProp,'Текст аннотации'))) | Where-Object { $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Edit } | Select-Object -First 1
    if (!$text) { throw 'Annotation text box missing' }
    $text.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($value)
    $submit=$editor.FindFirst($scope,(New-Object System.Windows.Automation.PropertyCondition($nameProp,$finish)))
    Invoke-Element $submit
}
$autoNote = @(foreach($el in (Current-Elements)) { if ($el.Current.Name -eq 'Добавлена точка в конце названия') { $el } })
if ($autoNote.Count) { throw 'Automatic caption still present' }
$manual = 'Уточнение от автора 12'
Edit-Note 'Добавить аннотацию' $manual 'Сохранить'
$visible = Wait-Element { param($e) $e.Current.Name -eq $manual } 'saved manual annotation'
$fixturePath = Join-Path $env:LOCALAPPDATA 'QuickBinds/library.json'
function Check-Saved([string]$expected) {
    $history = @((Get-Content -Raw -Encoding UTF8 $fixturePath | ConvertFrom-Json).windowsLocalChangeHistory)
    if ($history.Count -ne 2 -or [string]($history | Where-Object Id -eq 2).annotation -ne $expected) { throw 'Persisted annotation or event count is incorrect' }
}
Check-Saved $manual
Edit-Note 'Изменить аннотацию' 'Текст отменён' 'Отмена'
Check-Saved $manual
$field.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($manual)
$latest = Wait-Element { param($e) $e.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button -and $e.Current.Name -like '*Second fixture.*' } 'search by annotation'
$field.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue('')
Edit-Note 'Изменить аннотацию' '' 'Сохранить'
$cleared = Wait-Element { param($e) $e.Current.Name -eq 'Добавить аннотацию' } 'cleared annotation'
Check-Saved ''
$latest = Wait-Element { param($e) $e.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button -and $e.Current.Name -like '*Second fixture.*' } 'reloaded latest event'
Write-Output 'Verified adding, persisting, cancelling, searching and clearing a manual annotation on an existing event.'

Invoke-Element $latest
Wait-Comparison $false
$latest = Wait-Element { param($e) $e.Current.ControlType -eq [System.Windows.Automation.ControlType]::Button -and $e.Current.Name -like '*Second fixture.*' } 'closed card'
Invoke-Element $latest
Wait-Comparison $true
$field.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue('Archived phrase')
$first = Wait-Element { param($e) $e.Current.Name -like '*First fixture*' } 'event matched by its previous title'
$field.GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue('no-match-test-841403')
$empty = Wait-Element { param($e) $e.Current.Name -match 'не найден|ничего|не наш|нет.*измен|нет совпад|изменений нет' } 'empty search result'
Write-Output 'Verified real Windows history navigation, newest event, search by prior text and empty results.'
