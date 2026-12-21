unit Unit1;

interface

uses
	Classes, SysUtils, {$ifdef MSWINDOWS}Windows,{$endif}
	Forms, Controls, Graphics, Dialogs, ExtCtrls;

{$I consts.inc}
//{$define HASAMIGA}
type

{ TForm1 }

TForm1 = class(TForm)
	Timer1: TTimer;
	procedure FormCreate(Sender: TObject);
	procedure Exiting;
	procedure Timer1Timer(Sender: TObject);
	private

	public
	 procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
	 procedure FormMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
end;

var
	Form1: TForm1;
	po: TPoint;
	fntFromRes: boolean = false;
	filled: boolean = false;
	painted: boolean = false;
	{$ifdef Debug}
	created: boolean = false;
	drawed: boolean = false;
	{$endif}

procedure Draw(Canvas: TCanvas; wdth, hght: integer; prev: boolean);
function LoadFont(FontName: string): boolean;
implementation

{$R *.lfm}

const
	MM_MAX_NUMAXES = 16;

type
	PDesignVector = ^TDesignVector;
	TDesignVector = packed record
	dvReserved: DWORD;
	dvNumAxes: DWORD;
	dvValues: array[0..MM_MAX_NUMAXES-1] of Longint;
end;

{$ifdef MSWINDOWS}
function AddFontMemResourceEx(p1: Pointer; p2: DWORD; p3: PDesignVector; p4: LPDWORD): THandle; stdcall external 'gdi32.dll' name 'AddFontMemResourceEx';
function RemoveFontMemResourceEx(p1: THandle): BOOL; stdcall external 'gdi32.dll' name 'RemoveFontMemResourceEx';
{$else}
//ToDo howto load font from resource?
{$endif}
function LoadFont(FontName: string): boolean;
var
	s:TResourceStream;
	c:integer;
	hFont:THandle;
begin
	{$ifdef MSWINDOWS}
	try
		s:=TResourceStream.Create(hInstance, FontName, RT_RCDATA);
		hFont := AddFontMemResourceEx(s.Memory, s.Size, nil, @c);
	finally
		result:=(hFont<>0);
		s.Free;
	end;
	{$else}
	//ToDo load font from resource
	result:=false;
	{$endif}
end;

procedure Draw(Canvas: TCanvas; wdth, hght: integer; prev: boolean);
var
	ts, ds, ws, ch: string;
	tw, th: integer; // time coords
	dw, dh: integer; // date coords
	i, cellW, chW, cx: integer;
	ft, fd: integer;
	hours, minutes, seconds, tt: Word;
begin
	if not filled then begin
		{$ifdef MSWINDOWS}
		if prev then Canvas.Brush.Color:=$c8c8c8 else Canvas.Brush.Color:=bgColor;
		Canvas.Brush.Style:=bsSolid;
		Canvas.FillRect(0,0,wdth, hght);
		{$endif}
		filled:=true;
	end;
	DecodeTime(Now, hours, minutes, seconds, tt);


	ws:=FormatDateTime('ddd', Now);
{	case ws of
		'Пн': ws:='ND';
		'Вт': ws:='BT';
		'Ср': ws:='CP';
		'Чт': ws:='4T';
		'Пт': ws:='NT';
		'Сб': ws:='C6';
		'Вс': ws:='BC';
	end;
}
 {
	if ws='Пн' then ws:='ND' else
 	if ws='Вт' then ws:='BT' else
 	if ws='Ср' then ws:='CP' else
 	if ws='Чт' then ws:='4T' else
 	if ws='Пт' then ws:='NT' else
 	if ws='Сб' then ws:='C6' else
 	if ws='Вс' then ws:='BC';
	// }

	{$ifndef MSWINDOWS}
	if ws='Mon' then ws:='Пн' else
 	if ws='Tue' then ws:='Вт' else
 	if ws='Wen' then ws:='Ср' else
 	if ws='Thu' then ws:='Чт' else
 	if ws='Fre' then ws:='Пт' else
 	if ws='Сб' then ws:='Сб' else
 	if ws='Sun' then ws:='Вс';
	{$endif}

	//ws:=' - '+ws;
	//if not(painted) then begin
		ds:=ws+', '+FormatDateTime('dd.mm.yyyy', Now);
		if tt<500 then
			ts:=FormatDateTime('hh:nn:ss', Now)
		else
			ts:=FormatDateTime('hh nn ss', Now);

		with Canvas do
		begin
//		 Font.CharSet:=ANSI_CHARSET;
		 if prev then Brush.Color:=$c8c8c8 else Brush.Color:=bgColor;
		 Font.Size:=hght div 5;
		 cellW:=0;
		 for i:=0 to 9 do
		 begin
		  ch:=Chr(Ord('0')+i);
		  chW:=Font.GetTextWidth(ch);
		  if chW>cellW then cellW:=chW;
		 end;
		 if cellW<1 then cellW:=1;
		 tw:=(wdth-cellW*Length(ts)) div 2;
		 th:=(hght-Font.GetTextHeight('0')) div 3;
		 ft:=Font.Size;

		 Font.Size:=hght div 9;
		 dw:=(wdth-Font.GetTextWidth({ws+}ds)) div 2;
		 dh:=((hght-Font.GetTextHeight('0')) div 6) * 4;
		 fd:=Font.Size;

		 Font.Size:=ft;
		 Font.Color:=tmColor;
		 // Fixed-width cells for all characters, including blinking colons
		 for i:=1 to Length(ts) do
		 begin
		  if ts[i]=' ' then Continue;
		  ch:=Copy(ts,i,1);
		  chW:=Font.GetTextWidth(ch);
		  cx:=tw+(i-1)*cellW+(cellW-chW) div 2;
		  TextOut(cx,th,ch);
		 end;

		 Font.Size:=fd;
		 Font.Color:=dtColor;
		 TextOut(dw,dh,{ws+}ds);
		 painted:=true;
		end;
//	end;
		{$ifdef Debug}
		drawed:=true;
		{$endif}
end;

procedure TForm1.FormCreate(Sender: TObject);
begin
	{$ifdef MSWINDOWS}
	fntFromRes:=LoadFont(fontRes);
	{$endif}
	OnKeyDown:= FormKeyDown;
	OnMouseMove:= FormMouseMove;

	BorderStyle := bsNone;
	{$ifdef MSWINDOWS}
	WindowState := wsMaximized;
	{$else}
	WindowState := wsFullScreen;
	{$endif}

	{$ifdef MSWINDOWS}
	if fntFromRes then Canvas.Font.Name:=fontName else Canvas.Font.Name:=fontDef;
	{$else}
	Canvas.Font.Name:=fontDef;
	{$endif}

	{$ifdef MSWINDOWS}
		ShowCursor(false);
		GetCursorPos(po);
	{$else}
		Cursor:=crNone;
		po:=Mouse.CursorPos;
	{$endif}

	{$ifdef Debug}
	created:=true;
	{$endif}
end;

procedure TForm1.FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
	{$ifdef Debug}
	if Key=32 then Exiting;
	{$else}
	Exiting;
	{$endif}
end;

procedure TForm1.FormMouseMove(Sender: TObject; Shift: TShiftState; X, Y: Integer);
begin
	{$ifndef Debug}
	if (X <> po.x) or (Y <> po.y) then Exiting;
	{$endif}
end;

procedure TForm1.Exiting;
begin
	{$ifndef MSWINDOWS}
		Cursor:=crDefault;
	{$endif}
	Close;
end;

procedure TForm1.Timer1Timer(Sender: TObject);
begin
	Draw(Canvas, Width, Height, false);
end;


end.

