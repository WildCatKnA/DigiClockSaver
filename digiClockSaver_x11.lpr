{ Standalone FPC launcher for the native X11/XScreenSaver hack.
  Build without Lazarus:
    fpc -Mobjfpc -O2 -FUbuild-x11 -odigiClockSaver_x11 digiClockSaver_x11.lpr
}
program digiClockSaver_x11;

{$mode objfpc}{$H+}

uses
  uX11Saver;

begin
  RunX11Saver;
end.
