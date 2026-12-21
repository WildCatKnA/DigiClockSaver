# ClockSaver / DigiClock ScreenSaver

![screenshot](screenshot/sshot.png)

Скринсейвер с цифровыми часами в стиле семисегментного индикатора.

Часы отображаются шрифтом `Digital-7 Mono`, двоеточия мигают, но занимают
фиксированную ячейку — поэтому цифры не сдвигаются. Под часами выводится
сокращённое название дня недели по-русски и дата.

## Возможности

- время в формате `ЧЧ:ММ:СС`;
- мигающие двоеточия без смещения цифр;
- дата `дд.мм.гггг` и день недели;
- собственный шрифт `digimono.ttf` встроен в бинарники;
- на Linux работает как нативный XScreenSaver-хак без LCL/GTK;
- в папке `native/` есть отдельная сборка без LCL и для Windows, и для Linux;
- исходный Windows-проект на Lazarus/LCL сохранён без изменений.

## Две сборки

| Вариант | Где | LCL | Назначение |
|---|---|---|---|
| `native/` | `native/` | не нужен | Windows `.scr` + Linux/X11 XScreenSaver |
| LCL-проект | корень проекта | нужен | исходная Windows-версия в Lazarus |

## Linux / X11 / XScreenSaver (без LCL)

Нативный backend использует X11 + Xft + Fontconfig. Lazarus и LCL не нужны.

### Зависимости

Debian/Ubuntu:

```sh
sudo apt install fpc libx11-dev libxft-dev libfontconfig1-dev
```

Arch Linux:

```sh
sudo pacman -S fpc libx11 libxft fontconfig
```

Fedora:

```sh
sudo dnf install fpc libX11-devel libXft-devel fontconfig-devel
```

### Сборка

Из отдельной no-LCL ветки:

```sh
cd native
./build-x11.sh
```

Будет создан `native/digiClockSaver_x11`.

В корне проекта также остаётся `./build-x11.sh`, который собирает
`digiClockSaver_x11` из основного дерева.

### Запуск

Автономно, в собственном полноэкранном окне:

```sh
./digiClockSaver_x11 -standalone
```

На корневом окне X11:

```sh
./digiClockSaver_x11 -root
```

В существующем окне (например, для проверки):

```sh
./digiClockSaver_x11 -window 0x1234567
```

`XScreenSaver` сам передаёт идентификатор окна через переменную окружения
`XSCREENSAVER_WINDOW`; в этом режиме дополнительные аргументы не нужны.

### Подключение к XScreenSaver

Скопируйте бинарник в удобное место, например:

```sh
mkdir -p ~/.local/bin
cp native/digiClockSaver_x11 ~/.local/bin/
```

Затем добавьте строку в список `programs:` в `~/.xscreensaver` (путь должен
быть абсолютным):

```text
programs: \
  "ClockSaver" /home/user/.local/bin/digiClockSaver_x11 \n\
```

После изменения файла перезапустите XScreenSaver. Выбрать этот хак можно через
`xscreensaver-settings`.

### Параметры командной строки

```text
-window <id>   рисовать в существующем X11-окне
-root          рисовать на корневом окне
-standalone    создать собственное полноэкранное окно
-help          показать справку
```

Выход из автономного режима — по нажатию клавиши, кнопки мыши или движению
мыши.

## Windows (без LCL)

Отдельная Win32/GDI-версия находится в `native/` и не требует Lazarus/LCL.

### Сборка

На Windows с установленным FPC:

```bat
cd native
build-win.bat
```

Или вручную:

```bat
fpc -Mobjfpc -O2 -Sh -WG -Fi.. -odigiClockSaver.scr digiClockSaver_native.lpr
```

Кросс-компиляция из Linux (нужен FPC с target `x86_64-win64`):

```sh
cd native
./build-win.sh
```

Результат — `native/digiClockSaver.scr` (GUI-приложение, шрифт встроен).

### Аргументы Windows screensaver

```text
/s        запуск полноэкранного режима
/c        настройки (информационное окно)
/p <hwnd> предпросмотр в окне панели управления
```

## Windows (исходная LCL-версия)

Windows-версия на Lazarus/LCL остаётся в корне проекта:

1. Откройте `project1.lpi`.
2. Выберите режим сборки `Release-win`.
3. Соберите проект — получится `digiClockSaver.scr`.

Для этой сборки нужен Lazarus/LCL.

## Шрифт

`digimono.ttf` — шрифт `Digital-7 Mono`. В Linux-версии он встроен в бинарник
через сгенерированный файл `digimono_font.inc`; при необходимости шрифт
извлекается в кэш:

```text
$XDG_CACHE_HOME/clocksaver/digimono.ttf
```

или в `~/.cache/clocksaver/digimono.ttf`, либо во временный каталог.

Можно указать свой файл шрифта явно:

```sh
CLOCKSAVER_FONT=/path/to/digimono.ttf ./digiClockSaver_x11 -standalone
```

В Windows-версии без LCL шрифт подключается в память процесса через
`AddFontMemResourceEx`.

В `digimono.ttf` нет кириллицы, поэтому сокращение дня недели рисуется
системным моноширинным шрифтом.

## Структура проекта

```text
native/                     отдельная сборка без LCL
  uClockCore.pas            общее форматирование времени/даты
  uX11Saver.pas             нативный X11/Xft backend
  uWinSaver.pas             нативный Win32/GDI backend
  digiClockSaver_native.lpr точка входа native-сборки
  build-x11.sh              сборка Linux/X11
  build-win.sh              кросс-сборка Windows .scr из Linux
  build-win.bat             сборка Windows .scr на Windows

uX11Saver.pas               X11 backend основного дерева
digiClockSaver_x11.lpr      точка входа Linux-сборки основного дерева
build-x11.sh                сборка Linux-версии основного дерева
digimono_font.inc           TTF, встроенный в бинарники
digimono.ttf                исходный шрифт
unit1.pas                   LCL-форма и отрисовка
project1.lpr                точка входа Lazarus-проекта
project1.lpi                проект Lazarus
```
