program project1;

uses
	Interfaces, Graphics,
	{$ifdef MSWINDOWS}Windows,{$endif}
	Messages, Dialogs, Forms, Unit1
	{$ifndef MSWINDOWS}, uX11Saver{$endif};

{$I consts.inc}

{$R *.res}

{$ifdef MSWINDOWS}
var
	PrevWnd: hWnd;
	rect: TRect;
	can: TCanvas;

procedure Paint;
begin
	Draw(can, rect.Right - rect.Left, rect.Bottom - rect.Top, true);
end;

function MyWndProc(wnd: hWnd; msg: integer; wParam, lParam: longint): integer; stdcall;
begin
	case Msg of
		WM_DESTROY:
		begin
			PostQuitMessage(0);
			result := 0;
		end;
		WM_PAINT:
		begin
			paint;
			result := DefWindowProc(Wnd, Msg, wParam, lParam);
		end;
		else
			result := DefWindowProc(Wnd, Msg, wParam, lParam);
	end;
end;

procedure Preview;
const
	ClassName = myclass+#0;
var
	parent: hWnd;
	WndClass: TWndClass;
	msg: TMsg;
	code: integer;
begin
	val(ParamStr(2), parent, code);
	if (code <> 0) or (parent <= 0) then
		Exit;

	with WndClass do
	begin
		style := CS_PARENTDC;
		lpfnWndProc := addr(MyWndProc);
		cbClsExtra := 0;
		cbWndExtra := 0;
		hIcon := 0;
		hCursor := 0;
		hbrBackground := 1;
		lpszMenuName := nil;
		lpszClassName := ClassName;
	end;

	WndClass.hInstance := hInstance;
	Windows.RegisterClass(WndClass);

	GetWindowRect(Parent, rect);
	PrevWnd := CreateWindow(ClassName, SaverName,
	WS_CHILDWINDOW or WS_VISIBLE or WS_BORDER, 0, 0, rect.Right - rect.Left,
	rect.Bottom - rect.Top, Parent, 0, hInstance, nil);

	can := TCanvas.Create;
	can.Handle := GetDC(PrevWnd);
	fntFromRes:=LoadFont(fontRes);

	if fntFromRes then can.Font.Name:=fontName else can.Font.Name:=fontDef;

	repeat
		if PeekMessage(Msg, 0, 0, 0, PM_REMOVE) then
		begin
			if Msg.message = WM_QUIT then
				break;
			TranslateMessage(Msg);
			DispatchMessage(Msg);
		end
		else
			Paint;
	until
		false;
	ReleaseDC(PrevWnd, can.Handle);
	can.Destroy;
end;

var
	c: char;

begin
	RequireDerivedFormResource:=True;
	Application.Scaled:=True;

	if (ParamCount >= 1) and (Length(ParamStr(1)) > 1) then
		c := UpCase(ParamStr(1)[2])
	else
		c := #0;

	case c of
		'C': MessageDlg(
			'DigiClock ScreenSaver'#10#13+
			'(C) 2022, MadMax/KnA'#10#13+
			'This ScreenSaver have not Settings :-('#10#13+
			'Maybe it will in Future i think :-)',
			mtInformation,[mbOK],0
		);

		'P': Preview;
		'S':
		begin
			Application.Initialize;
			Application.CreateForm(TForm1, Form1);
			Application.Run;
		end;
		else
		begin
			Application.Initialize;
			Application.Run;
		end;
	end;
////////////////////////////////////////////////////////////////////////////////
{$else}
// Native X11/XScreenSaver backend: draws into the window supplied by
// XScreenSaver (XSCREENSAVER_WINDOW) or works standalone when launched directly.
begin
	RunX11Saver;
{$endif}

end.

