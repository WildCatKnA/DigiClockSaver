unit uWinSaver;

{ Native Win32/GDI screensaver backend.

  Does not use LCL or Lazarus. Supports the standard Windows screensaver
  command line:
    /s        run full-screen
    /p <hwnd> preview inside the given parent window
    /c        show the (informational) settings dialog
}

{$mode objfpc}{$H+}

interface

procedure RunWinSaver;

implementation

uses
  SysUtils, Windows,
  uClockCore;

{$I ../consts.inc}
{$I ../digimono_font.inc}

function AddFontMemResourceEx(pFileView: Pointer; cbSize: DWORD;
  pvReserved: Pointer; pcFonts: LPDWORD): THandle; stdcall;
  external 'gdi32.dll' name 'AddFontMemResourceEx';
function RemoveFontMemResourceEx(fh: THandle): BOOL; stdcall;
  external 'gdi32.dll' name 'RemoveFontMemResourceEx';

const
  TimerId = 1;
  TimerIntervalMs = 100;

type
  TWinSaver = class
  private
    FWindow: HWND;
    FParent: HWND;
    FPreview: Boolean;
    FHInstance: HINST;
    FCursorHidden: Boolean;
    FFontRes: THandle;
    FBundledFont: Boolean;
    FTimeFont, FDateFont, FWdFont: HFONT;
    FTimeCellW: Integer;
    FBgBrush: HBRUSH;
    FMemDC: HDC;
    FMemBmp: HBITMAP;
    FOldBmp: HGDIOBJ;
    FBackW, FBackH: Integer;
    FWidth, FHeight: Integer;
    FHasPointerStart: Boolean;
    FStartX, FStartY: Integer;
    function MakeFont(const Face: string; PixelHeight: Integer): HFONT;
    procedure FreeFonts;
    procedure LoadFonts;
    procedure RegisterBundledFont;
    procedure DestroyBackBuffer;
    function EnsureBackBuffer(TargetDC: HDC): Boolean;
    function TextWidth(DC: HDC; const S: UnicodeString): Integer;
    function TextHeight(DC: HDC; const S: UnicodeString): Integer;
    procedure DrawClock(DC: HDC);
    procedure Render(TargetDC: HDC);
    function CreateMainWindow: Boolean;
    function HandleMessage(hwnd: HWND; msg: UINT; wParam: WPARAM;
      lParam: LPARAM): LRESULT;
  public
    constructor Create;
    destructor Destroy; override;
    function Init: Boolean;
    function Run: Integer;
  end;

var
  GSaver: TWinSaver = nil;

function WndProc(hwnd: HWND; msg: UINT; wParam: WPARAM;
  lParam: LPARAM): LRESULT; stdcall;
begin
  if GSaver <> nil then
    Result := GSaver.HandleMessage(hwnd, msg, wParam, lParam)
  else
    Result := DefWindowProcW(hwnd, msg, wParam, lParam);
end;

constructor TWinSaver.Create;
begin
  inherited Create;
  GSaver := Self;
end;

destructor TWinSaver.Destroy;
begin
  FreeFonts;
  DestroyBackBuffer;
  if FBgBrush <> 0 then
  begin
    DeleteObject(FBgBrush);
    FBgBrush := 0;
  end;
  if FCursorHidden then
  begin
    ShowCursor(True);
    FCursorHidden := False;
  end;
  if FFontRes <> 0 then
  begin
    RemoveFontMemResourceEx(FFontRes);
    FFontRes := 0;
  end;
  if GSaver = Self then
    GSaver := nil;
  inherited Destroy;
end;

procedure TWinSaver.RegisterBundledFont;
var
  NumFonts: DWORD;
begin
  FBundledFont := False;
  NumFonts := 0;
  FFontRes := AddFontMemResourceEx(@EmbeddedFontData[0], EmbeddedFontSize,
    nil, @NumFonts);
  FBundledFont := (FFontRes <> 0) and (NumFonts > 0);
end;

function TWinSaver.MakeFont(const Face: string; PixelHeight: Integer): HFONT;
var
  FaceW: UnicodeString;
begin
  if PixelHeight < 1 then
    PixelHeight := 1;
  FaceW := UTF8Decode(Face);
  Result := CreateFontW(-PixelHeight, 0, 0, 0, FW_NORMAL, 0, 0, 0,
    DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
    ANTIALIASED_QUALITY, DEFAULT_PITCH or FF_DONTCARE, PWideChar(FaceW));
end;

procedure TWinSaver.FreeFonts;
begin
  if FTimeFont <> 0 then
  begin
    DeleteObject(FTimeFont);
    FTimeFont := 0;
  end;
  if FDateFont <> 0 then
  begin
    DeleteObject(FDateFont);
    FDateFont := 0;
  end;
  if FWdFont <> 0 then
  begin
    DeleteObject(FWdFont);
    FWdFont := 0;
  end;
  FTimeCellW := 0;
end;

procedure TWinSaver.LoadFonts;
var
  TimePt, DatePt, TimePx, DatePx: Integer;
  DC: HDC;
  OldFont: HGDIOBJ;
  I, W: Integer;
  Digit: UnicodeString;
begin
  FreeFonts;

  TimePt := FHeight div 5;
  if TimePt < 1 then
    TimePt := 1;
  DatePt := FHeight div 9;
  if DatePt < 1 then
    DatePt := 1;
  TimePx := PixelSizeFromPt(TimePt);
  DatePx := PixelSizeFromPt(DatePt);

  if FBundledFont then
  begin
    FTimeFont := MakeFont('Digital-7', TimePx);
    FDateFont := MakeFont('Digital-7', DatePx);
  end;
  if FTimeFont = 0 then
    FTimeFont := MakeFont('Courier New', TimePx);
  if FDateFont = 0 then
    FDateFont := MakeFont('Courier New', DatePx);
  FWdFont := MakeFont('Courier New', DatePx);
  if FWdFont = 0 then
    FWdFont := MakeFont('Consolas', DatePx);

  { The widest digit defines the fixed cell width for the clock. }
  DC := GetDC(FWindow);
  if (DC <> 0) and (FTimeFont <> 0) then
  begin
    OldFont := SelectObject(DC, FTimeFont);
    for I := 0 to 9 do
    begin
      Digit := UTF8Decode(Chr(Ord('0') + I));
      W := TextWidth(DC, Digit);
      if W > FTimeCellW then
        FTimeCellW := W;
    end;
    SelectObject(DC, OldFont);
    ReleaseDC(FWindow, DC);
  end;
  if FTimeCellW < 1 then
    FTimeCellW := 1;
end;

procedure TWinSaver.DestroyBackBuffer;
begin
  if FMemDC <> 0 then
  begin
    if FOldBmp <> 0 then
    begin
      SelectObject(FMemDC, FOldBmp);
      FOldBmp := 0;
    end;
    if FMemBmp <> 0 then
    begin
      DeleteObject(FMemBmp);
      FMemBmp := 0;
    end;
    DeleteDC(FMemDC);
    FMemDC := 0;
  end;
  FBackW := 0;
  FBackH := 0;
end;

function TWinSaver.EnsureBackBuffer(TargetDC: HDC): Boolean;
var
  R: TRect;
  W, H: Integer;
begin
  Result := False;
  if (FWindow = 0) or (TargetDC = 0) then
    Exit;

  GetClientRect(FWindow, R);
  W := R.Right - R.Left;
  H := R.Bottom - R.Top;
  if (W < 1) or (H < 1) then
    Exit;
  FWidth := W;
  FHeight := H;

  if FMemDC = 0 then
    FMemDC := CreateCompatibleDC(TargetDC);
  if FMemDC = 0 then
    Exit;

  if (FMemBmp = 0) or (FBackW <> W) or (FBackH <> H) then
  begin
    if FOldBmp <> 0 then
    begin
      SelectObject(FMemDC, FOldBmp);
      FOldBmp := 0;
    end;
    if FMemBmp <> 0 then
    begin
      DeleteObject(FMemBmp);
      FMemBmp := 0;
    end;
    FMemBmp := CreateCompatibleBitmap(TargetDC, W, H);
    if FMemBmp = 0 then
      Exit;
    FOldBmp := SelectObject(FMemDC, FMemBmp);
    FBackW := W;
    FBackH := H;
    LoadFonts;
  end;

  Result := True;
end;

function TWinSaver.TextWidth(DC: HDC; const S: UnicodeString): Integer;
var
  Size: TSize;
begin
  Result := 0;
  if (DC = 0) or (S = '') then
    Exit;
  FillChar(Size, SizeOf(Size), 0);
  if GetTextExtentPoint32W(DC, PWideChar(S), Length(S), @Size) then
    Result := Size.cx;
end;

function TWinSaver.TextHeight(DC: HDC; const S: UnicodeString): Integer;
var
  Size: TSize;
begin
  Result := 0;
  if (DC = 0) or (S = '') then
    Exit;
  FillChar(Size, SizeOf(Size), 0);
  if GetTextExtentPoint32W(DC, PWideChar(S), Length(S), @Size) then
    Result := Size.cy;
end;

procedure TWinSaver.DrawClock(DC: HDC);
var
  Hours, Minutes, Seconds, MS: Word;
  TimeStr: string;
  WdU, RestU, Ch: UnicodeString;
  TimeH, DateH, Th, Dh, CellW, TotalW, Left, X, I, ChW: Integer;
  WdW, RestW: Integer;
  OldFont: HGDIOBJ;
  R: TRect;
begin
  if (DC = 0) or (FBgBrush = 0) then
    Exit;

  R.Left := 0;
  R.Top := 0;
  R.Right := FWidth;
  R.Bottom := FHeight;
  FillRect(DC, R, FBgBrush);
  SetBkMode(DC, TRANSPARENT);

  DecodeTime(Now, Hours, Minutes, Seconds, MS);
  TimeStr := TimeText(Now, MS < 500);

  if FTimeFont <> 0 then
  begin
    OldFont := SelectObject(DC, FTimeFont);
    SetTextColor(DC, COLORREF(tmColor));
    CellW := FTimeCellW;
    if CellW < 1 then
      CellW := 1;
    TotalW := CellW * Length(TimeStr);
    Left := (FWidth - TotalW) div 2;
    TimeH := TextHeight(DC, UTF8Decode('0'));
    Th := (FHeight - TimeH) div 3;
    if Th < 0 then
      Th := 0;
    for I := 1 to Length(TimeStr) do
    begin
      if TimeStr[I] = ' ' then
        Continue;
      Ch := UTF8Decode(Copy(TimeStr, I, 1));
      ChW := TextWidth(DC, Ch);
      X := Left + (I - 1) * CellW + (CellW - ChW) div 2;
      TextOutW(DC, X, Th, PWideChar(Ch), Length(Ch));
    end;
    SelectObject(DC, OldFont);
  end;

  if FDateFont <> 0 then
  begin
    WdU := UTF8Decode(WeekDayShortRu(DayOfWeek(Now)));
    RestU := UTF8Decode(DateRestText(Now));

    if FWdFont <> 0 then
    begin
      OldFont := SelectObject(DC, FWdFont);
      WdW := TextWidth(DC, WdU);
      SelectObject(DC, OldFont);
    end
    else
      WdW := 0;

    OldFont := SelectObject(DC, FDateFont);
    RestW := TextWidth(DC, RestU);
    DateH := TextHeight(DC, UTF8Decode('0'));
    SelectObject(DC, OldFont);

    TotalW := WdW + RestW;
    Left := (FWidth - TotalW) div 2;
    Dh := ((FHeight - DateH) div 6) * 4;
    if Dh < 0 then
      Dh := 0;

    SetTextColor(DC, COLORREF(dtColor));
    if (FWdFont <> 0) and (WdU <> '') then
    begin
      OldFont := SelectObject(DC, FWdFont);
      TextOutW(DC, Left, Dh, PWideChar(WdU), Length(WdU));
      SelectObject(DC, OldFont);
    end;
    if RestU <> '' then
    begin
      OldFont := SelectObject(DC, FDateFont);
      TextOutW(DC, Left + WdW, Dh, PWideChar(RestU), Length(RestU));
      SelectObject(DC, OldFont);
    end;
  end;
end;

procedure TWinSaver.Render(TargetDC: HDC);
begin
  if not EnsureBackBuffer(TargetDC) then
    Exit;
  DrawClock(FMemDC);
  BitBlt(TargetDC, 0, 0, FWidth, FHeight, FMemDC, 0, 0, SRCCOPY);
end;

function TWinSaver.CreateMainWindow: Boolean;
var
  WC: WNDCLASSW;
  ClassNameW, TitleW: UnicodeString;
  R: TRect;
  FPointerStart: TPoint;
  X, Y, W, H: Integer;
  ExStyle, Style: DWORD;
begin
  Result := False;
  FHInstance := GetModuleHandleW(nil);
  ClassNameW := UTF8Decode(myClass);

  FillChar(WC, SizeOf(WC), 0);
  WC.style := CS_HREDRAW or CS_VREDRAW;
  WC.lpfnWndProc := @WndProc;
  WC.cbClsExtra := 0;
  WC.cbWndExtra := 0;
  WC.hInstance := FHInstance;
  WC.hIcon := 0;
  WC.hCursor := 0;
  WC.hbrBackground := 0;
  WC.lpszMenuName := nil;
  WC.lpszClassName := PWideChar(ClassNameW);
  if RegisterClassW(WC) = 0 then
    Exit;

  if FPreview then
  begin
    GetClientRect(FParent, R);
    W := R.Right - R.Left;
    H := R.Bottom - R.Top;
    if W < 1 then
      W := 1;
    if H < 1 then
      H := 1;
    ExStyle := 0;
    Style := WS_CHILD or WS_VISIBLE;
    FWindow := CreateWindowExW(ExStyle, PWideChar(ClassNameW), '',
      Style, 0, 0, W, H, FParent, 0, FHInstance, nil);
  end
  else
  begin
    X := GetSystemMetrics(SM_XVIRTUALSCREEN);
    Y := GetSystemMetrics(SM_YVIRTUALSCREEN);
    W := GetSystemMetrics(SM_CXVIRTUALSCREEN);
    H := GetSystemMetrics(SM_CYVIRTUALSCREEN);
    if W < 1 then
    begin
      X := 0;
      Y := 0;
      W := GetSystemMetrics(SM_CXSCREEN);
      H := GetSystemMetrics(SM_CYSCREEN);
    end;
    if (W < 1) or (H < 1) then
      Exit;
    TitleW := UTF8Decode(SaverName);
    ExStyle := WS_EX_TOPMOST;
    Style := WS_POPUP or WS_VISIBLE;
    FWindow := CreateWindowExW(ExStyle, PWideChar(ClassNameW),
      PWideChar(TitleW), Style, X, Y, W, H, 0, 0, FHInstance, nil);
  end;

  if FWindow = 0 then
    Exit;

  FWidth := W;
  FHeight := H;

  if not FPreview then
  begin
    ShowWindow(FWindow, SW_SHOW);
    SetWindowPos(FWindow, HWND_TOPMOST, 0, 0, 0, 0,
      SWP_NOMOVE or SWP_NOSIZE or SWP_SHOWWINDOW);
    SetForegroundWindow(FWindow);
    SetFocus(FWindow);
    ShowCursor(False);
    FCursorHidden := True;
    FHasPointerStart := GetCursorPos(FPointerStart);
    if not FHasPointerStart then
    begin
      FStartX := 0;
      FStartY := 0;
    end
    else
    begin
      FStartX := FPointerStart.X;
      FStartY := FPointerStart.Y;
    end;
  end;

  UpdateWindow(FWindow);
  SetTimer(FWindow, TimerId, TimerIntervalMs, nil);
  Result := True;
end;

function TWinSaver.HandleMessage(hwnd: HWND; msg: UINT; wParam: WPARAM;
  lParam: LPARAM): LRESULT;
var
  PS: TPaintStruct;
  DC: HDC;
  W, H, DX, DY: Integer;
  P: TPoint;
begin
  if FWindow = 0 then
    FWindow := hwnd;

  case msg of
    WM_ERASEBKGND:
      begin
        Result := 1;
        Exit;
      end;

    WM_PAINT:
      begin
        FillChar(PS, SizeOf(PS), 0);
        DC := BeginPaint(hwnd, @PS);
        if DC <> 0 then
        begin
          Render(DC);
          EndPaint(hwnd, @PS);
        end;
        Result := 0;
        Exit;
      end;

    WM_SIZE:
      begin
        W := Integer(lParam and $FFFF);
        H := Integer((lParam shr 16) and $FFFF);
        if (W > 0) and (H > 0) and ((W <> FWidth) or (H <> FHeight)) then
        begin
          FWidth := W;
          FHeight := H;
          DestroyBackBuffer;
          LoadFonts;
        end;
        InvalidateRect(hwnd, nil, False);
        Result := 0;
        Exit;
      end;

    WM_TIMER:
      begin
        InvalidateRect(hwnd, nil, False);
        Result := 0;
        Exit;
      end;

    WM_SETCURSOR:
      begin
        if not FPreview then
        begin
          SetCursor(0);
          Result := 1;
          Exit;
        end;
      end;

    WM_KEYDOWN, WM_SYSKEYDOWN, WM_LBUTTONDOWN, WM_RBUTTONDOWN,
    WM_MBUTTONDOWN, WM_XBUTTONDOWN:
      begin
        if not FPreview then
          PostQuitMessage(0);
        Result := 0;
        Exit;
      end;

    WM_MOUSEMOVE:
      begin
        if not FPreview and FHasPointerStart then
        begin
          if GetCursorPos(P) then
          begin
            DX := P.X - FStartX;
            DY := P.Y - FStartY;
            if DX < 0 then
              DX := -DX;
            if DY < 0 then
              DY := -DY;
            if (DX > 2) or (DY > 2) then
              PostQuitMessage(0);
          end;
        end;
        Result := 0;
        Exit;
      end;

    WM_CLOSE:
      begin
        DestroyWindow(hwnd);
        Result := 0;
        Exit;
      end;

    WM_DESTROY:
      begin
        KillTimer(hwnd, TimerId);
        DestroyBackBuffer;
        FreeFonts;
        if FCursorHidden then
        begin
          ShowCursor(True);
          FCursorHidden := False;
        end;
        PostQuitMessage(0);
        Result := 0;
        Exit;
      end;
  end;

  Result := DefWindowProcW(hwnd, msg, wParam, lParam);
end;

function TWinSaver.Init: Boolean;
var
  Arg, ArgMode, ParentStr: string;
  Code: Integer;
  ParentValue: QWord;
  MsgText: UnicodeString;
begin
  Result := False;
  FPreview := False;
  FParent := 0;
  FWindow := 0;
  FCursorHidden := False;
  FFontRes := 0;
  FBundledFont := False;
  FTimeFont := 0;
  FDateFont := 0;
  FWdFont := 0;
  FTimeCellW := 0;
  FMemDC := 0;
  FMemBmp := 0;
  FOldBmp := 0;
  FBackW := 0;
  FBackH := 0;
  FWidth := 0;
  FHeight := 0;
  FHasPointerStart := False;
  FStartX := 0;
  FStartY := 0;

  ArgMode := 'S';
  ParentStr := '';
  if ParamCount >= 1 then
  begin
    Arg := ParamStr(1);
    if (Length(Arg) >= 2) and (Arg[1] in ['/', '-']) then
      ArgMode := UpCase(Arg[2])
    else if Length(Arg) >= 1 then
      ArgMode := UpCase(Arg[1]);
    if ParamCount >= 2 then
      ParentStr := ParamStr(2);
  end;

  if ArgMode = 'C' then
  begin
    MsgText := UTF8Decode(
      'DigiClock ScreenSaver'#13#10 +
      '(C) 2022, MadMax/KnA'#13#10 +
      'This ScreenSaver have not Settings :-(' + #13#10 +
      'Maybe it will in Future i think :-)');
    MessageBoxW(0, PWideChar(MsgText), PWideChar(UTF8Decode(SaverName)),
      MB_OK or MB_ICONINFORMATION);
    Exit(False);
  end;

  if ArgMode = 'P' then
  begin
    if ParentStr = '' then
      Exit(False);
    Code := 0;
    ParentValue := 0;
    Val(ParentStr, ParentValue, Code);
    if (Code <> 0) or (ParentValue = 0) then
      Exit(False);
    FPreview := True;
    FParent := HWND(ParentValue);
  end;

  RegisterBundledFont;
  FBgBrush := CreateSolidBrush(COLORREF(bgColor));
  if FBgBrush = 0 then
    Exit(False);

  Result := CreateMainWindow;
end;

function TWinSaver.Run: Integer;
var
  Msg: TMSG;
begin
  Result := 0;
  while GetMessageW(Msg, 0, 0, 0) do
  begin
    TranslateMessage(Msg);
    DispatchMessageW(Msg);
  end;
end;

procedure RunWinSaver;
var
  Saver: TWinSaver;
begin
  Saver := TWinSaver.Create;
  try
    if Saver.Init then
      Saver.Run;
  finally
    Saver.Free;
  end;
end;

end.
