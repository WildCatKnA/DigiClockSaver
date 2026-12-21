unit uX11Saver;

{ Native X11/Xft screensaver backend for Linux.

  Compatible with XScreenSaver hacks:
    - XScreenSaver sets the target window in the XSCREENSAVER_WINDOW
      environment variable (one process/window per monitor);
    - older versions pass "-window <id>";
    - the program draws into that foreign window and never creates its own
      window unless none was supplied (standalone mode).

  Supported command line options:
    -window <id>   draw into an existing X11 window
    -root          draw on the root window
    -standalone    create an own fullscreen window (exit on key/mouse)
    -help          show usage
}

{$mode objfpc}{$H+}
{$packrecords c}

interface

procedure RunX11Saver;

implementation

uses
  Classes, SysUtils, BaseUnix,
  X, Xlib, Xutil, Xrender, Xft, Fontconfig;

{$I consts.inc}
{$I digimono_font.inc}

const
  libFontconfigSo = 'libfontconfig.so';

type
  PXRenderColor = ^TXRenderColor;
  PXftColor = ^TXftColor;

  { Xft functions not declared in FPC's stock xft.pp }
  function XftColorAllocValue(dpy: PDisplay; visual: PVisual;
    cmap: TColormap; color: PXRenderColor; result: PXftColor): cint; cdecl;
    external libXft;
  procedure XftColorFree(dpy: PDisplay; visual: PVisual;
    cmap: TColormap; color: PXftColor); cdecl; external libXft;
  procedure XftDrawRect(draw: PXftDraw; color: PXftColor;
    x, y: cint; width, height: cuint); cdecl; external libXft;

  { Fontconfig functions needed to register the bundled TTF at runtime }
  function FcInit: cint; cdecl; external libFontconfigSo;
  function FcConfigAppFontAddFile(config: pointer; afile: PChar): cint; cdecl;
    external libFontconfigSo;

type
  TX11Saver = class
  private
    FDpy: PDisplay;
    FTarget: TWindow;
    FScreen: cint;
    FVisual: PVisual;
    FColormap: TColormap;
    FDepth: cint;
    FWidth, FHeight: cint;
    FStandalone: Boolean;
    FOwnWindow: TWindow;
    FCursor: TCursor;
    FHasCursor: Boolean;
    FKeysGrabbed: Boolean;
    FQuit: Boolean;
    FStartX, FStartY: cint;
    FHasPointerStart: Boolean;
    FPixmap: TPixmap;
    FGC: TGC;
    FXftDraw: PXftDraw;
    FTimeFont, FDateFont, FWdFont: PXftFont;
    FBgColor, FTimeColor, FDateColor: TXftColor;
    FBgAlloc, FTimeAlloc, FDateAlloc: Boolean;
    FBundledFont: Boolean;
    FTimeCellW: cint;
    function ParseWindowId(const S: string; out Id: TWindow): Boolean;
    procedure LoadBundledFont;
    function ExtractEmbeddedFont: string;
    procedure AllocColors;
    procedure FreeColors;
    procedure FreeFonts;
    procedure DestroyBuffers;
    function OpenFont(const Family: string; PixelSize: cint): PXftFont;
    function OpenPreferredFont(PixelSize: cint; WantBundled: Boolean): PXftFont;
    procedure LoadFonts;
    procedure CreateBuffers;
    procedure SetupTarget;
    function SetupForeignWindow(Win: TWindow): Boolean;
    function CreateStandaloneWindow: Boolean;
    function TextWidth(Font: PXftFont; const S: string): cint;
    procedure Render;
    procedure HandleEvent(var Ev: TXEvent);
  public
    constructor Create;
    destructor Destroy; override;
    function Init: Boolean;
    function Run: Integer;
  end;

var
  GSignalQuit: Boolean = False;

procedure HandleTermSignal(Sig: cint); cdecl;
begin
  GSignalQuit := True;
end;

function IgnoreXError(dpy: PDisplay; Ev: PXErrorEvent): cint; cdecl;
begin
  Result := 0;
end;

function ColorComponent16(Value: LongInt; Shift: Integer): Word;
var
  B: Byte;
begin
  B := Byte((Value shr Shift) and $FF);
  Result := Word((B shl 8) or B);
end;

function WeekDayShortRu(D: Word): string;
begin
  { FPC DayOfWeek: 1 = Sunday, 2 = Monday ... 7 = Saturday }
  case D of
    2: Result := 'Пн';
    3: Result := 'Вт';
    4: Result := 'Ср';
    5: Result := 'Чт';
    6: Result := 'Пт';
    7: Result := 'Сб';
  else
    Result := 'Вс';
  end;
end;

function PixelSizeFromPt(Pt: cint): cint;
begin
  { Approximate the original LCL point sizes at 96 DPI }
  Result := (Pt * 4) div 3;
  if Result < 1 then
    Result := 1;
end;

function IsRegularFile(const Path: string): Boolean;
begin
  Result := (Path <> '') and FileExists(Path);
end;

function TX11Saver.ParseWindowId(const S: string; out Id: TWindow): Boolean;
var
  T: string;
  Code: Integer;
  V: QWord;
begin
  Result := False;
  Id := 0;
  T := Trim(S);
  if T = '' then
    Exit;
  if (Length(T) > 2) and (T[1] = '0') and (T[2] in ['x', 'X']) then
    T := '$' + Copy(T, 3, Length(T));
  Val(T, V, Code);
  if Code = 0 then
  begin
    Id := TWindow(V);
    Result := Id <> 0;
  end;
end;

function TX11Saver.ExtractEmbeddedFont: string;

  function TryExtractTo(const Path: string): Boolean;
  var
    FS: TFileStream;
    TmpPath: string;
  begin
    Result := False;
    if IsRegularFile(Path) then
    begin
      try
        FS := TFileStream.Create(Path, fmOpenRead or fmShareDenyNone);
        try
          if FS.Size = EmbeddedFontSize then
          begin
            Result := True;
            Exit;
          end;
        finally
          FS.Free;
        end;
      except
        { Rewrite the file below if it is unreadable or stale. }
      end;
    end;

    if not ForceDirectories(ExtractFileDir(Path)) then
      Exit;
    TmpPath := Path + '.' + IntToStr(fpGetPID) + '.tmp';
    try
      FS := TFileStream.Create(TmpPath, fmCreate);
      try
        FS.WriteBuffer(EmbeddedFontData[0], EmbeddedFontSize);
      finally
        FS.Free;
      end;
      Result := RenameFile(TmpPath, Path);
      if not Result then
        Result := IsRegularFile(Path);
    except
      Result := False;
    end;
    if (not Result) and IsRegularFile(TmpPath) then
      DeleteFile(TmpPath);
  end;

var
  CacheBase, HomeDir, XdgDir, Path: string;
begin
  Result := '';
  XdgDir := GetEnvironmentVariable('XDG_CACHE_HOME');
  HomeDir := GetEnvironmentVariable('HOME');
  if XdgDir <> '' then
    CacheBase := IncludeTrailingPathDelimiter(XdgDir) + 'clocksaver'
  else if HomeDir <> '' then
    CacheBase := IncludeTrailingPathDelimiter(HomeDir) + '.cache' +
      PathDelim + 'clocksaver'
  else
    CacheBase := '';

  if CacheBase <> '' then
  begin
    Path := IncludeTrailingPathDelimiter(CacheBase) + 'digimono.ttf';
    if TryExtractTo(Path) then
    begin
      Result := Path;
      Exit;
    end;
  end;

  Path := IncludeTrailingPathDelimiter(GetTempDir) + 'digiClockSaver-' +
    IntToStr(fpGetUID) + '-digimono.ttf';
  if TryExtractTo(Path) then
    Result := Path;
end;

procedure TX11Saver.LoadBundledFont;
var
  ExePath, ExeDir, HomeDir: string;
  Candidate: string;

  function TryFile(const Path: string): Boolean;
  begin
    Result := False;
    if not IsRegularFile(Path) then
      Exit;
    if FcConfigAppFontAddFile(nil, PChar(Path)) <> 0 then
    begin
      FBundledFont := True;
      Result := True;
    end;
  end;

begin
  FBundledFont := False;
  FcInit;

  Candidate := GetEnvironmentVariable('CLOCKSAVER_FONT');
  if TryFile(Candidate) then
    Exit;

  ExePath := fpReadLink('/proc/self/exe');
  if ExePath <> '' then
    ExeDir := ExtractFileDir(ExePath)
  else
    ExeDir := ExtractFileDir(ExpandFileName(ParamStr(0)));

  if ExeDir <> '' then
  begin
    if TryFile(IncludeTrailingPathDelimiter(ExeDir) + 'digimono.ttf') then
      Exit;
    if TryFile(IncludeTrailingPathDelimiter(ExeDir) + 'fonts' +
      PathDelim + 'digimono.ttf') then
      Exit;
  end;

  if TryFile(IncludeTrailingPathDelimiter(GetCurrentDir) + 'digimono.ttf') then
    Exit;

  { Prefer the copy embedded into the executable over whatever may happen to
    be installed system-wide; if no writable cache/temp directory exists,
    fall through to the system font locations below. }
  Candidate := ExtractEmbeddedFont;
  if (Candidate <> '') and TryFile(Candidate) then
    Exit;

  if TryFile('/usr/local/share/fonts/digimono.ttf') then
    Exit;
  if TryFile('/usr/share/fonts/truetype/digimono.ttf') then
    Exit;

  HomeDir := GetEnvironmentVariable('HOME');
  if HomeDir <> '' then
  begin
    if TryFile(IncludeTrailingPathDelimiter(HomeDir) + '.local' + PathDelim +
      'share' + PathDelim + 'fonts' + PathDelim + 'digimono.ttf') then
      Exit;
  end;
end;

procedure TX11Saver.AllocColors;
var
  C: TXRenderColor;
begin
  C.alpha := $FFFF;

  C.red := ColorComponent16(bgColor, 0);
  C.green := ColorComponent16(bgColor, 8);
  C.blue := ColorComponent16(bgColor, 16);
  FBgAlloc := XftColorAllocValue(FDpy, FVisual, FColormap, @C, @FBgColor) <> 0;

  C.red := ColorComponent16(tmColor, 0);
  C.green := ColorComponent16(tmColor, 8);
  C.blue := ColorComponent16(tmColor, 16);
  FTimeAlloc := XftColorAllocValue(FDpy, FVisual, FColormap, @C, @FTimeColor) <> 0;

  C.red := ColorComponent16(dtColor, 0);
  C.green := ColorComponent16(dtColor, 8);
  C.blue := ColorComponent16(dtColor, 16);
  FDateAlloc := XftColorAllocValue(FDpy, FVisual, FColormap, @C, @FDateColor) <> 0;
end;

procedure TX11Saver.FreeColors;
begin
  if FDpy = nil then
    Exit;
  if FBgAlloc then
  begin
    XftColorFree(FDpy, FVisual, FColormap, @FBgColor);
    FBgAlloc := False;
  end;
  if FTimeAlloc then
  begin
    XftColorFree(FDpy, FVisual, FColormap, @FTimeColor);
    FTimeAlloc := False;
  end;
  if FDateAlloc then
  begin
    XftColorFree(FDpy, FVisual, FColormap, @FDateColor);
    FDateAlloc := False;
  end;
end;

procedure TX11Saver.FreeFonts;
begin
  if FDpy = nil then
    Exit;
  if FTimeFont <> nil then
  begin
    XftFontClose(FDpy, FTimeFont);
    FTimeFont := nil;
  end;
  if FDateFont <> nil then
  begin
    XftFontClose(FDpy, FDateFont);
    FDateFont := nil;
  end;
  if FWdFont <> nil then
  begin
    XftFontClose(FDpy, FWdFont);
    FWdFont := nil;
  end;
end;

procedure TX11Saver.DestroyBuffers;
begin
  FreeFonts;
  if FXftDraw <> nil then
  begin
    XftDrawDestroy(FXftDraw);
    FXftDraw := nil;
  end;
  if (FDpy <> nil) and (FGC <> nil) then
  begin
    XFreeGC(FDpy, FGC);
    FGC := nil;
  end;
  if (FDpy <> nil) and (FPixmap <> 0) then
  begin
    XFreePixmap(FDpy, FPixmap);
    FPixmap := 0;
  end;
end;

function TX11Saver.OpenFont(const Family: string; PixelSize: cint): PXftFont;
var
  Pattern, EscapedFamily: string;
  I: Integer;
begin
  if PixelSize < 1 then
    PixelSize := 1;

  { FcNameParse treats an unescaped '-' as the size separator, so a family
    such as 'Digital-7' would otherwise be parsed as family 'Digital', size 7
    and silently fall back to another font. }
  EscapedFamily := '';
  for I := 1 to Length(Family) do
  begin
    if Family[I] in ['-', '\', ':', ',', '='] then
      EscapedFamily := EscapedFamily + '\';
    EscapedFamily := EscapedFamily + Family[I];
  end;

  Pattern := Format('%s:pixelsize=%d', [EscapedFamily, PixelSize]);
  Result := XftFontOpenName(FDpy, FScreen, PChar(Pattern));
end;

function TX11Saver.OpenPreferredFont(PixelSize: cint; WantBundled: Boolean): PXftFont;
begin
  Result := nil;
  if WantBundled and FBundledFont then
    Result := OpenFont(fontName, PixelSize);
  if Result = nil then
    Result := OpenFont(fontDef, PixelSize);
  if Result = nil then
    Result := OpenFont('monospace', PixelSize);
  if Result = nil then
    Result := OpenFont('sans-serif', PixelSize);
  if Result = nil then
    Result := OpenFont('fixed', PixelSize);
end;

procedure TX11Saver.LoadFonts;
const
  Digits = '0123456789';
var
  TimePt, DatePt: cint;
  TimePx, DatePx: cint;
  I, W: cint;
  S: string;
begin
  FreeFonts;
  FTimeCellW := 0;

  TimePt := FHeight div 5;
  if TimePt < 1 then
    TimePt := 1;
  DatePt := FHeight div 9;
  if DatePt < 1 then
    DatePt := 1;

  TimePx := PixelSizeFromPt(TimePt);
  DatePx := PixelSizeFromPt(DatePt);

  FTimeFont := OpenPreferredFont(TimePx, True);
  FDateFont := OpenPreferredFont(DatePx, True);

  { Use the widest digit as the fixed cell width for the clock. Colons are
    centered in a cell of the same width, so blinking doesn't shift digits. }
  if FTimeFont <> nil then
  begin
    for I := 1 to Length(Digits) do
    begin
      S := Copy(Digits, I, 1);
      W := TextWidth(FTimeFont, S);
      if W > FTimeCellW then
        FTimeCellW := W;
    end;
  end;
  if FTimeCellW < 1 then
    FTimeCellW := 1;

  { The bundled Digital-7 font has no Cyrillic glyphs, so the Russian
    weekday abbreviation is drawn with a system monospace font. }
  FWdFont := OpenFont(fontDef, DatePx);
  if FWdFont = nil then
    FWdFont := OpenFont('monospace', DatePx);
  if FWdFont = nil then
    FWdFont := OpenPreferredFont(DatePx, False);
end;

procedure TX11Saver.CreateBuffers;
begin
  DestroyBuffers;
  if (FDpy = nil) or (FWidth <= 0) or (FHeight <= 0) then
    Exit;

  FPixmap := XCreatePixmap(FDpy, FTarget, FWidth, FHeight, FDepth);
  if FPixmap = 0 then
    Exit;
  FGC := XCreateGC(FDpy, FPixmap, 0, nil);
  FXftDraw := XftDrawCreate(FDpy, FPixmap, FVisual, FColormap);
  if FXftDraw = nil then
    Exit;

  LoadFonts;
end;

procedure TX11Saver.SetupTarget;
begin
  DestroyBuffers;
  FreeColors;
  AllocColors;
  CreateBuffers;
end;

function TX11Saver.SetupForeignWindow(Win: TWindow): Boolean;
var
  Attrs: TXWindowAttributes;
begin
  Result := False;
  FillChar(Attrs, SizeOf(Attrs), 0);
  if XGetWindowAttributes(FDpy, Win, @Attrs) = 0 then
  begin
    WriteLn(StdErr, SaverName, ': cannot get attributes of window ',
      IntToHex(QWord(Win), 1));
    Exit;
  end;

  FTarget := Win;
  FScreen := XScreenNumberOfScreen(Attrs.screen);
  FVisual := Attrs.visual;
  FColormap := Attrs.colormap;
  if FColormap = 0 then
    FColormap := XDefaultColormap(FDpy, FScreen);
  FDepth := Attrs.depth;
  FWidth := Attrs.width;
  FHeight := Attrs.height;
  if FWidth < 1 then
    FWidth := 1;
  if FHeight < 1 then
    FHeight := 1;

  { We only need redraw and destroy notifications; input and locking are
    handled by XScreenSaver in foreign-window mode. }
  XSelectInput(FDpy, FTarget, clong(ExposureMask or StructureNotifyMask));

  SetupTarget;
  Result := (FXftDraw <> nil) and (FTimeFont <> nil) and (FDateFont <> nil);
  if not Result then
    WriteLn(StdErr, SaverName, ': failed to initialize Xft rendering');
end;

function TX11Saver.CreateStandaloneWindow: Boolean;
var
  Root: TWindow;
  SW, SH: cint;
  Attr: TXSetWindowAttributes;
  BlankData: Byte;
  PM: TPixmap;
  XColor: TXColor;
begin
  Result := False;
  FScreen := XDefaultScreen(FDpy);
  FVisual := XDefaultVisual(FDpy, FScreen);
  FColormap := XDefaultColormap(FDpy, FScreen);
  FDepth := XDefaultDepth(FDpy, FScreen);
  Root := XDefaultRootWindow(FDpy);
  SW := XDisplayWidth(FDpy, FScreen);
  SH := XDisplayHeight(FDpy, FScreen);
  if (SW < 1) or (SH < 1) then
    Exit;

  FillChar(Attr, SizeOf(Attr), 0);
  Attr.override_redirect := 1;
  Attr.background_pixel := 0;
  Attr.border_pixel := 0;
  Attr.colormap := FColormap;
  Attr.event_mask := clong(ExposureMask or StructureNotifyMask or KeyPressMask or
    ButtonPressMask or PointerMotionMask);

  FOwnWindow := XCreateWindow(FDpy, Root, 0, 0, SW, SH, 0, FDepth, InputOutput,
    FVisual, culong(CWOverrideRedirect or CWBackPixel or CWBorderPixel or
    CWColormap or CWEventMask), @Attr);
  if FOwnWindow = 0 then
    Exit;

  FTarget := FOwnWindow;
  FWidth := SW;
  FHeight := SH;
  FStandalone := True;

  BlankData := 0;
  PM := XCreateBitmapFromData(FDpy, Root, @BlankData, 1, 1);
  if PM <> 0 then
  begin
    FillChar(XColor, SizeOf(XColor), 0);
    FCursor := XCreatePixmapCursor(FDpy, PM, PM, @XColor, @XColor, 0, 0);
    XFreePixmap(FDpy, PM);
    if FCursor <> 0 then
    begin
      XDefineCursor(FDpy, FOwnWindow, FCursor);
      FHasCursor := True;
    end;
  end;

  XStoreName(FDpy, FOwnWindow, PChar(SaverName));
  XMapRaised(FDpy, FOwnWindow);
  XSetInputFocus(FDpy, FOwnWindow, RevertToPointerRoot, CurrentTime);
  FKeysGrabbed := XGrabKeyboard(FDpy, FOwnWindow, 1, GrabModeAsync,
    GrabModeAsync, CurrentTime) = GrabSuccess;
  XSync(FDpy, False);

  SetupTarget;
  Result := (FXftDraw <> nil) and (FTimeFont <> nil) and (FDateFont <> nil);
end;

function TX11Saver.TextWidth(Font: PXftFont; const S: string): cint;
var
  Ext: TXGlyphInfo;
begin
  Result := 0;
  if (Font = nil) or (S = '') then
    Exit;
  FillChar(Ext, SizeOf(Ext), 0);
  XftTextExtentsUtf8(FDpy, Font, PChar(S), Length(S), Ext);
  Result := Ext.xOff;
  if Result <= 0 then
    Result := Ext.width;
end;

procedure TX11Saver.Render;
var
  Hours, Minutes, Seconds, MS: Word;
  TimeStr, WdStr, DateRest, Ch: string;
  TimeH, DateH: cint;
  Tw, Th, Dh, Baseline, CellW, TotalW, ChW, I: cint;
  WdW, RestW, XPos: cint;
begin
  if (FDpy = nil) or (FXftDraw = nil) or (FPixmap = 0) then
    Exit;

  if FBgAlloc then
    XftDrawRect(FXftDraw, @FBgColor, 0, 0, cuint(FWidth), cuint(FHeight));

  DecodeTime(Now, Hours, Minutes, Seconds, MS);
  if MS < 500 then
    TimeStr := FormatDateTime('hh:nn:ss', Now)
  else
    TimeStr := FormatDateTime('hh nn ss', Now);

  if (FTimeFont <> nil) and FTimeAlloc then
  begin
    CellW := FTimeCellW;
    if CellW < 1 then
      CellW := 1;
    TotalW := CellW * Length(TimeStr);
    Tw := (FWidth - TotalW) div 2;
    TimeH := FTimeFont^.ascent + FTimeFont^.descent;
    Th := (FHeight - TimeH) div 3;
    if Th < 0 then
      Th := 0;
    Baseline := Th + FTimeFont^.ascent;
    for I := 1 to Length(TimeStr) do
    begin
      if TimeStr[I] = ' ' then
        Continue;
      Ch := Copy(TimeStr, I, 1);
      ChW := TextWidth(FTimeFont, Ch);
      XPos := Tw + (I - 1) * CellW + (CellW - ChW) div 2;
      XftDrawStringUtf8(FXftDraw, FTimeColor, FTimeFont, XPos, Baseline,
        PChar(Ch), Length(Ch));
    end;
  end;

  if (FDateFont <> nil) and FDateAlloc then
  begin
    WdStr := WeekDayShortRu(DayOfWeek(Now));
    DateRest := ', ' + FormatDateTime('dd.mm.yyyy', Now);

    if FWdFont <> nil then
      WdW := TextWidth(FWdFont, WdStr)
    else
      WdW := 0;
    RestW := TextWidth(FDateFont, DateRest);
    TotalW := WdW + RestW;
    XPos := (FWidth - TotalW) div 2;

    DateH := FDateFont^.ascent + FDateFont^.descent;
    Dh := ((FHeight - DateH) div 6) * 4;
    if Dh < 0 then
      Dh := 0;
    Baseline := Dh + FDateFont^.ascent;

    if FWdFont <> nil then
      XftDrawStringUtf8(FXftDraw, FDateColor, FWdFont, XPos, Baseline,
        PChar(WdStr), Length(WdStr));
    XftDrawStringUtf8(FXftDraw, FDateColor, FDateFont, XPos + WdW, Baseline,
      PChar(DateRest), Length(DateRest));
  end;

  if FGC <> nil then
  begin
    XCopyArea(FDpy, FPixmap, FTarget, FGC, 0, 0, cuint(FWidth),
      cuint(FHeight), 0, 0);
    XFlush(FDpy);
  end;
end;

procedure TX11Saver.HandleEvent(var Ev: TXEvent);
var
  W, H: cint;
  DX, DY: cint;
begin
  case Ev._type of
    Expose:
      if Ev.xexpose.window = FTarget then
        Render;
    ConfigureNotify:
      if Ev.xconfigure.window = FTarget then
      begin
        W := Ev.xconfigure.width;
        H := Ev.xconfigure.height;
        if W < 1 then
          W := 1;
        if H < 1 then
          H := 1;
        if (W <> FWidth) or (H <> FHeight) then
        begin
          FWidth := W;
          FHeight := H;
          SetupTarget;
        end;
        Render;
      end;
    DestroyNotify:
      if Ev.xdestroywindow.window = FTarget then
        FQuit := True;
    KeyPress, ButtonPress:
      if FStandalone then
        FQuit := True;
    MotionNotify:
      if FStandalone and FHasPointerStart then
      begin
        DX := Ev.xmotion.x_root - FStartX;
        DY := Ev.xmotion.y_root - FStartY;
        if (DX < 0) then
          DX := -DX;
        if (DY < 0) then
          DY := -DY;
        if (DX > 2) or (DY > 2) then
          FQuit := True;
      end;
  end;
end;

constructor TX11Saver.Create;
begin
  inherited Create;
  FScreen := 0;
  FStandalone := False;
  FHasPointerStart := False;
  FQuit := False;
end;

destructor TX11Saver.Destroy;
begin
  DestroyBuffers;
  FreeColors;

  if FDpy <> nil then
  begin
    if FKeysGrabbed then
      XUngrabKeyboard(FDpy, CurrentTime);
    if FHasCursor then
    begin
      XFreeCursor(FDpy, FCursor);
      FHasCursor := False;
    end;
    if FStandalone and (FOwnWindow <> 0) then
    begin
      XDestroyWindow(FDpy, FOwnWindow);
      FOwnWindow := 0;
    end;
    XCloseDisplay(FDpy);
    FDpy := nil;
  end;

  inherited Destroy;
end;

function TX11Saver.Init: Boolean;
var
  I: Integer;
  Arg, EnvWin, ArgWin: string;
  RootFlag, StandaloneFlag, HelpFlag: Boolean;
  WinId: TWindow;
  RootRet, ChildRet: TWindow;
  RTX, RTY, WinX, WinY: cint;
  Mask: cuint;
begin
  Result := False;
  EnvWin := Trim(GetEnvironmentVariable('XSCREENSAVER_WINDOW'));
  ArgWin := '';
  RootFlag := False;
  StandaloneFlag := False;
  HelpFlag := False;

  I := 1;
  while I <= ParamCount do
  begin
    Arg := ParamStr(I);
    if (Arg = '-window') or (Arg = '--window') then
    begin
      if I < ParamCount then
      begin
        Inc(I);
        ArgWin := ParamStr(I);
      end;
    end
    else if (Copy(Arg, 1, 9) = '--window=') or (Copy(Arg, 1, 8) = '-window=') then
    begin
      if Copy(Arg, 1, 9) = '--window=' then
        ArgWin := Copy(Arg, 10, Length(Arg))
      else
        ArgWin := Copy(Arg, 9, Length(Arg));
    end
    else if (Arg = '-root') or (Arg = '--root') then
      RootFlag := True
    else if (Arg = '-standalone') or (Arg = '--standalone') then
      StandaloneFlag := True
    else if (Arg = '-help') or (Arg = '--help') or (Arg = '-h') then
      HelpFlag := True;
    Inc(I);
  end;

  if HelpFlag then
  begin
    WriteLn('Usage: ', ExtractFileName(ParamStr(0)), ' [options]');
    WriteLn('  -window <id>   draw into an existing X11 window');
    WriteLn('  -root          draw on the root window');
    WriteLn('  -standalone    create an own fullscreen window');
    WriteLn('  -help          show this help');
    WriteLn('XScreenSaver passes the target window in XSCREENSAVER_WINDOW.');
    Exit;
  end;

  FDpy := XOpenDisplay(nil);
  if FDpy = nil then
  begin
    WriteLn(StdErr, SaverName, ': cannot open X display (is DISPLAY set?)');
    Exit;
  end;

  XSetErrorHandler(@IgnoreXError);
  LoadBundledFont;

  if EnvWin <> '' then
  begin
    if not ParseWindowId(EnvWin, WinId) then
    begin
      WriteLn(StdErr, SaverName, ': invalid XSCREENSAVER_WINDOW value: ', EnvWin);
      Exit;
    end;
    Result := SetupForeignWindow(WinId);
  end
  else if ArgWin <> '' then
  begin
    if not ParseWindowId(ArgWin, WinId) then
    begin
      WriteLn(StdErr, SaverName, ': invalid window id: ', ArgWin);
      Exit;
    end;
    Result := SetupForeignWindow(WinId);
  end
  else if RootFlag then
  begin
    WinId := XDefaultRootWindow(FDpy);
    Result := SetupForeignWindow(WinId);
  end
  else
  begin
    { Standalone mode when neither XScreenSaver nor -window/-root supplied a
      target window; StandaloneFlag is accepted for clarity/compatibility. }
    if StandaloneFlag or (not RootFlag and (ArgWin = '') and (EnvWin = '')) then
    begin
      Result := CreateStandaloneWindow;
      if Result then
      begin
        FHasPointerStart := XQueryPointer(FDpy, FOwnWindow, @RootRet,
          @ChildRet, @RTX, @RTY, @WinX, @WinY, @Mask);
        if FHasPointerStart then
        begin
          FStartX := RTX;
          FStartY := RTY;
        end;
      end;
    end;
  end;
end;

function TX11Saver.Run: Integer;
var
  Ev: TXEvent;
  NextTick: QWord;
begin
  Result := 0;
  if FDpy = nil then
  begin
    Result := 1;
    Exit;
  end;

  GSignalQuit := False;
  fpSignal(SIGINT, @HandleTermSignal);
  fpSignal(SIGTERM, @HandleTermSignal);

  NextTick := 0;
  Render;

  while (not FQuit) and (not GSignalQuit) do
  begin
    while XPending(FDpy) > 0 do
    begin
      XNextEvent(FDpy, @Ev);
      HandleEvent(Ev);
      if FQuit or GSignalQuit then
        Break;
    end;
    if FQuit or GSignalQuit then
      Break;

    if GetTickCount64 >= NextTick then
    begin
      Render;
      NextTick := GetTickCount64 + 100;
    end;
    Sleep(20);
  end;
end;

procedure RunX11Saver;
var
  Saver: TX11Saver;
  RC: Integer;
begin
  RC := 1;
  Saver := TX11Saver.Create;
  try
    if Saver.Init then
      RC := Saver.Run;
  finally
    Saver.Free;
  end;
  if RC <> 0 then
    Halt(RC);
end;

end.
