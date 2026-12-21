unit uClockCore;

{ Platform-independent clock formatting shared by the native backends. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

{ Returns the Russian weekday abbreviation encoded as UTF-8 bytes. }
function WeekDayShortRu(D: Word): string;

{ hh:nn:ss while the colons are visible, hh nn ss while they are hidden. }
function TimeText(const T: TDateTime; BlinkOn: Boolean): string;

{ ", dd.mm.yyyy" }
function DateRestText(const T: TDateTime): string;

{ Approximates LCL point sizes at 96 DPI. }
function PixelSizeFromPt(Pt: Integer): Integer;

implementation

function WeekDayShortRu(D: Word): string;
begin
  { FPC DayOfWeek: 1 = Sunday, 2 = Monday ... 7 = Saturday.
    UTF-8 is spelled out explicitly so the result does not depend on the
    source-file or system codepage. }
  case D of
    2: Result := #$D0#$9F#$D0#$BD; { Пн }
    3: Result := #$D0#$92#$D1#$82; { Вт }
    4: Result := #$D0#$A1#$D1#$80; { Ср }
    5: Result := #$D0#$A7#$D1#$82; { Чт }
    6: Result := #$D0#$9F#$D1#$82; { Пт }
    7: Result := #$D0#$A1#$D0#$B1; { Сб }
  else
    Result := #$D0#$92#$D1#$81; { Вс }
  end;
end;

function TimeText(const T: TDateTime; BlinkOn: Boolean): string;
begin
  if BlinkOn then
    Result := FormatDateTime('hh:nn:ss', T)
  else
    Result := FormatDateTime('hh nn ss', T);
end;

function DateRestText(const T: TDateTime): string;
begin
  Result := ', ' + FormatDateTime('dd.mm.yyyy', T);
end;

function PixelSizeFromPt(Pt: Integer): Integer;
begin
  Result := (Pt * 4) div 3;
  if Result < 1 then
    Result := 1;
end;

end.
