{ Native ClockSaver entry point for Windows and Linux/X11, without LCL.

  Linux:   ./build-x11.sh
  Windows: ./build-win.sh   (cross-compile with FPC, or compile on Windows)
}

program digiClockSaver_native;

{$mode objfpc}{$H+}

uses
  {$ifdef MSWINDOWS}
  uWinSaver
  {$else}
  uX11Saver
  {$endif};

begin
  {$ifdef MSWINDOWS}
  RunWinSaver;
  {$else}
  RunX11Saver;
  {$endif}
end.
