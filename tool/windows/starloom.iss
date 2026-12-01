; Starloom installer for Windows (built by GitHub Actions with Inno Setup).
; Installs per-user (no admin prompt) and installs over the old version,
; so your library, playlists and settings stay put.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#define AppGuid "CEBD12F0-CB30-4BCC-B49E-82FB47766167"
#ifndef SourceDir
  #define SourceDir "..\..\build\windows\x64\runner\Release"
#endif

[Setup]
AppId={{{#AppGuid}}
AppName=Starloom
AppVersion={#AppVersion}
AppPublisher=FTSFrosTy
AppPublisherURL=https://github.com/FTSFrosTy/Starloom
AppSupportURL=https://github.com/FTSFrosTy/Starloom/blob/main/docs/INSTALL.md
AppUpdatesURL=https://github.com/FTSFrosTy/Starloom/releases/latest
DefaultDirName={localappdata}\Programs\Starloom
DefaultGroupName=Starloom
DisableProgramGroupPage=yes
DisableDirPage=yes
DisableReadyPage=yes
PrivilegesRequired=lowest
OutputBaseFilename=Starloom-Setup
OutputDir=..\..\dist
SetupIconFile=..\icon\app_icon.ico
UninstallDisplayIcon={app}\Starloom.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
; Close Starloom if it's open so the files can be replaced.
CloseApplications=force
RestartApplications=no
AppVerName=Starloom {#AppVersion}
VersionInfoVersion={#AppVersion}

[Tasks]
Name: "desktopicon"; Description: "Put a Starloom shortcut on the desktop"; GroupDescription: "Shortcuts:"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Starloom"; Filename: "{app}\Starloom.exe"
Name: "{userdesktop}\Starloom"; Filename: "{app}\Starloom.exe"; Tasks: desktopicon

[Registry]
; starloom:// links open Starloom (the party page's "Open in Starloom" button).
Root: HKCU; Subkey: "Software\Classes\starloom"; ValueType: string; ValueName: ""; ValueData: "URL:Starloom"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\starloom"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\starloom\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\Starloom.exe,0"
Root: HKCU; Subkey: "Software\Classes\starloom\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\Starloom.exe"" ""%1"""

[Run]
Filename: "{app}\Starloom.exe"; Description: "Open Starloom"; Flags: nowait postinstall

[Code]
const
  UninstKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{{#AppGuid}}_is1';

var
  OldCopies: TStringList;

// Already installed? Then this run is an update: no questions, keep the
// shortcut choices from last time, just replace the files.
function IsUpdate: Boolean;
begin
  Result := RegKeyExists(HKCU, UninstKey) or RegKeyExists(HKLM, UninstKey);
end;

procedure InitializeWizard;
begin
  if IsUpdate then
  begin
    WizardForm.Caption := 'Updating Starloom';
    WizardForm.FinishedHeadingLabel.Caption := 'Starloom is updated';
  end;
end;

function ShouldSkipPage(PageID: Integer): Boolean;
begin
  Result := (PageID = wpSelectTasks) and IsUpdate;
end;

// Point any old Starloom shortcut (pinned taskbar / Start, desktop, Start menu)
// at the installed copy, so the pinned icon always opens the newest version.
procedure FixShortcuts(Dir: String);
var
  FR: TFindRec;
  Sh, Lnk: Variant;
  Target, NewExe: String;
begin
  if not DirExists(Dir) then Exit;
  NewExe := ExpandConstant('{app}\Starloom.exe');
  if FindFirst(AddBackslash(Dir) + '*.lnk', FR) then
  try
    repeat
      try
        Sh := CreateOleObject('WScript.Shell');
        Lnk := Sh.CreateShortcut(AddBackslash(Dir) + FR.Name);
        Target := Lnk.TargetPath;
        if (CompareText(ExtractFileName(Target), 'Starloom.exe') = 0) and (CompareText(Target, NewExe) <> 0) then
        begin
          Lnk.TargetPath := NewExe;
          Lnk.WorkingDirectory := ExpandConstant('{app}');
          Lnk.IconLocation := NewExe + ',0';
          Lnk.Save;
          Log('Retargeted shortcut ' + FR.Name + ' (was ' + Target + ')');
        end;
      except
        Log('Could not read shortcut ' + FR.Name);
      end;
    until not FindNext(FR);
  finally
    FindClose(FR);
  end;
end;

function HasStarloomExe(Dir: String; Depth: Integer): Boolean;
var
  FR: TFindRec;
begin
  Result := FileExists(AddBackslash(Dir) + 'Starloom.exe');
  if Result or (Depth <= 0) then Exit;
  if FindFirst(AddBackslash(Dir) + '*', FR) then
  try
    repeat
      if ((FR.Attributes and FILE_ATTRIBUTE_DIRECTORY) <> 0) and (FR.Name <> '.') and (FR.Name <> '..') then
        Result := HasStarloomExe(AddBackslash(Dir) + FR.Name, Depth - 1);
    until Result or not FindNext(FR);
  finally
    FindClose(FR);
  end;
end;

// Old unzipped copies (folders named Starloom... that hold a Starloom.exe)
// and the downloaded Starloom zips, in Downloads / Desktop / Documents.
procedure FindOldCopies(Root: String);
var
  FR: TFindRec;
  Name, Path, Src: String;
begin
  if not DirExists(Root) then Exit;
  Src := Lowercase(AddBackslash(ExpandConstant('{src}')));
  if FindFirst(AddBackslash(Root) + '*', FR) then
  try
    repeat
      Name := Lowercase(FR.Name);
      Path := AddBackslash(Root) + FR.Name;
      if (Pos('starloom', Name) > 0) and (Name <> '.') and (Name <> '..') then
      begin
        if (FR.Attributes and FILE_ATTRIBUTE_DIRECTORY) <> 0 then
        begin
          // Never the folder this installer is running from, never the install.
          if (Pos(Lowercase(AddBackslash(Path)), Src) <> 1)
            and (CompareText(Path, ExpandConstant('{app}')) <> 0)
            and HasStarloomExe(Path, 3) then
            OldCopies.Add(Path);
        end
        else if ExtractFileExt(Name) = '.zip' then
          OldCopies.Add(Path);
      end;
    until not FindNext(FR);
  finally
    FindClose(FR);
  end;
end;

procedure CleanUpOldCopies;
var
  I, Code: Integer;
  List: String;
begin
  if RegValueExists(HKCU, 'Software\FTSFrosTy\Starloom', 'KeepOldCopies') then Exit;
  // In-app updates run silently: don't ask (or remember a "no") then.
  if WizardSilent then Exit;
  OldCopies := TStringList.Create;
  try
    FindOldCopies(ExpandConstant('{%USERPROFILE}\Downloads'));
    FindOldCopies(ExpandConstant('{userdesktop}'));
    FindOldCopies(ExpandConstant('{userdocs}'));
    if OldCopies.Count = 0 then Exit;

    List := '';
    for I := 0 to OldCopies.Count - 1 do
      if I < 12 then List := List + #13#10 + '  ' + OldCopies[I];
    if OldCopies.Count > 12 then
      List := List + #13#10 + '  ...and ' + IntToStr(OldCopies.Count - 12) + ' more';

    if SuppressibleMsgBox('Found old copies of Starloom from earlier downloads:' + #13#10 + List + #13#10#13#10 +
      'Delete them? Your library, playlists and settings are kept (they are stored separately), ' +
      'and the installed Starloom is the one your shortcuts open now.',
      mbConfirmation, MB_YESNO, IDNO) <> IDYES then
    begin
      // Said no: don't ask again on every update.
      RegWriteDWordValue(HKCU, 'Software\FTSFrosTy\Starloom', 'KeepOldCopies', 1);
      Exit;
    end;

    // An old copy that's still open would keep its files locked.
    Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM Starloom.exe', '', SW_HIDE, ewWaitUntilTerminated, Code);
    for I := 0 to OldCopies.Count - 1 do
    begin
      if DirExists(OldCopies[I]) then
        DelTree(OldCopies[I], True, True, True)
      else
        DeleteFile(OldCopies[I]);
      Log('Removed old copy ' + OldCopies[I]);
    end;
  finally
    OldCopies.Free;
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
  begin
    FixShortcuts(ExpandConstant('{userappdata}\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'));
    FixShortcuts(ExpandConstant('{userappdata}\Microsoft\Internet Explorer\Quick Launch\User Pinned\StartMenu'));
    FixShortcuts(ExpandConstant('{userdesktop}'));
    FixShortcuts(ExpandConstant('{userprograms}'));
    CleanUpOldCopies;
  end;
end;
