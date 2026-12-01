# Run after `flutter create` on the Windows build machine. Applies Starloom's
# Windows settings to the generated windows/ folder.
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..\..')

Copy-Item tool/icon/app_icon.ico windows/runner/resources/app_icon.ico -Force

$main = 'windows/runner/main.cpp'
$src = Get-Content $main -Raw
$src = $src -replace 'L"starloom"', 'L"Starloom"'

if ($src -notmatch 'app_links_plugin_c_api') {
  $src = $src -replace '(#include <windows.h>)', "`$1`r`n#include `"app_links/app_links_plugin_c_api.h`""

  # Only one Starloom: a second launch (or a starloom:// link) goes to the
  # window that's already open instead of opening another.
  $helper = @'

namespace {
HWND FindOpenStarloom() {
  struct State { HWND found; wchar_t ourExe[MAX_PATH]; };
  State s = {};
  GetModuleFileNameW(nullptr, s.ourExe, MAX_PATH);
  EnumWindows([](HWND hwnd, LPARAM lp) -> BOOL {
    auto* s = reinterpret_cast<State*>(lp);
    wchar_t cls[64] = {};
    GetClassNameW(hwnd, cls, 64);
    if (_wcsicmp(cls, L"FLUTTER_RUNNER_WIN32_WINDOW") != 0) return TRUE;
    DWORD pid = 0;
    GetWindowThreadProcessId(hwnd, &pid);
    if (pid == GetCurrentProcessId()) return TRUE;
    HANDLE h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!h) return TRUE;
    wchar_t exe[MAX_PATH] = {};
    DWORD len = MAX_PATH;
    QueryFullProcessImageNameW(h, 0, exe, &len);
    CloseHandle(h);
    if (_wcsicmp(exe, s->ourExe) == 0) { s->found = hwnd; return FALSE; }
    return TRUE;
  }, reinterpret_cast<LPARAM>(&s));
  return s.found;
}

bool FocusOpenStarloom() {
  HWND hwnd = FindOpenStarloom();
  if (!hwnd) return false;
  WINDOWPLACEMENT place = {sizeof(WINDOWPLACEMENT)};
  GetWindowPlacement(hwnd, &place);
  ShowWindow(hwnd, place.showCmd == SW_SHOWMINIMIZED ? SW_RESTORE
                   : place.showCmd == SW_SHOWMAXIMIZED ? SW_SHOWMAXIMIZED : SW_NORMAL);
  SetForegroundWindow(hwnd);
  return true;
}
}  // namespace

'@
  $src = $src -replace '(\r?\nint APIENTRY wWinMain)', "$helper`$1"
  $src = $src -replace '(_In_ int show_command\) \{)', "`$1`r`n  // A starloom:// link goes to the open Starloom (and brings it forward).`r`n  if (SendAppLinkToInstance()) return EXIT_SUCCESS;`r`n  // Opened again with no link: show the one that's already open.`r`n  if (FocusOpenStarloom()) return EXIT_SUCCESS;`r`n"
}
Set-Content $main $src -NoNewline
if ((Get-Content $main -Raw) -notmatch 'FocusOpenStarloom\(\)\) return') { throw 'main.cpp patch did not apply' }
# The webview plugin still uses <experimental/coroutine>, which new MSVC
# refuses unless this is defined (Microsoft's own suggested switch).
$cm = 'windows/CMakeLists.txt'
$cmSrc = Get-Content $cm -Raw
if ($cmSrc -notmatch 'SILENCE_EXPERIMENTAL_COROUTINE') {
  Add-Content $cm "`r`nif(TARGET flutter_inappwebview_windows_plugin)`r`n  target_compile_definitions(flutter_inappwebview_windows_plugin PRIVATE _SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)`r`nendif()`r`n"
}

Write-Host '--- main.cpp after patch ---'
Get-Content $main | Select-Object -First 60
