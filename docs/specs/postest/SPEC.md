# POS Printer Test V3.5C: functional and protocol specification

Status: complete (static analysis). Open questions are listed in §7.

Source: `input/Utilities impresora/POS Printer Test/POS Printer Test.exe` (PE32, statically linked Unicode MFC, VS2015). Main class `CJSPRINTDlg`.
Method: static analysis only. The tools were resource dumps, recovery of the MFC message maps, Ghidra 12.2 headless decompilation, radare2, and Unicorn emulation of individual handlers. The emulation stubs the Win32/MFC calls and captures every call to the send routine `send(buf,len)` at `0x41b9f0`. The binary was never executed.

Conventions:
- `ctl NNNN` is a dialog control ID.
- `@xxxxxx` is the handler virtual address.
- Bytes are hex.
- `{..}` is a variable byte.
- Confidence levels:
  - **E**: emulated, the bytes were captured from the real code.
  - **D**: read from the decompile or disassembly.
  - **I**: inferred.

Language: global `DAT_005e4024`; 0 = English, 1 = Chinese (default 1). Every message has an EN and a ZH variant. The Chinese captions come from the RC templates (lang 2052). The English captions are applied at runtime by per-dialog functions (main: `@412fd0`).

---

## 1. Transport layer

The global port selector is `DAT_005de018`: 0 = LPT, 1 = COM, 2 = USB, 3 = NET (default 3).
- `send(buf,len)` @41b9f0 dispatches on the selector and returns non-zero on success.
- Open @41b710; close all ports @410fc0.

### 1.1 LPT (open @4170b0, write @417180)
- `CreateFileW(name, GENERIC_WRITE…)`. The name comes from combo `ctl 1007` (LPT1..LPTn).
- COMMTIMEOUTS: ReadInterval 0, ReadTotalConst 20, ReadTotalMult 20, WriteTotalConst 2000, WriteTotalMult 1.
- Every write is `PurgeComm(PURGE_TXCLEAR|PURGE_RXCLEAR = 0x0C)` followed by `WriteFile`.

### 1.2 COM (open @409490)
- The port name is prefixed with `\\.\` when it is longer than 4 characters (COM10+).
- Timeouts: read 0/20/20, write 0/0.
- DCB handling, with a bug:
  - The app calls `GetCommState`, then zeroes the DCB.
  - It then sets `BaudRate`, `Parity` (`5e4015`), `ByteSize` (`5de020`, default 8), `StopBits` (`5e4014`) and `fDtrControl=DTR_CONTROL_ENABLE`.
  - `fOutxCtsFlow` is set when the flow index is ≥ 2.
  - Flow helper @417cc0: XonChar 0x11, XoffChar 0x13, `fRtsControl=ENABLE`. Index 1 → fOutX and fInX. Index 3 → RTS plus Xon/Xoff.
  - **Because DCBlength=0, `SetCommState` probably fails on real Windows. The rebuild must set the port properly** (macOS: termios).
- The baud combo `ctl 1009` is filled from DLGINIT: 1200, 2400, 4800, 9600, 19200, 38400, 57600, 115200, 128000. Default 9600 (`[Printer Set] BaudRate Select`).
- The port combo `ctl 1008` is rebuilt at runtime as COM1..COM255.
- The flow combo `ctl 1021` has None / Xon/Xoff / RTS / RTS + Xon/Xoff. Default index 2 (RTS).
- The data-bits, parity and stop-bits parameters are set in the Port Settings dialog 132 (§3.15).

### 1.3 USB (open @41daa0)
- Device discovery uses `SetupDiGetClassDevs(GUID_DEVINTERFACE_USBPRINT {28D78FAD-5A12-11D1-AE5B-0000F803A8C2}, DIGCF_PRESENT|DIGCF_DEVICEINTERFACE)` and enumerates at most 20 interfaces.
- The device path is accepted when its lowercased characters 8..24 contain any of these vendor IDs:
  - `vid_067b`
  - `vid_0416` (Winbond/Xprinter)
  - `vid_0483` (STM)
  - `vid_1fc9` (NXP)
  - `vid_1cbe` (TI)
  - `vid_0471` (Philips)
  - `vid_0519`
- The first match is opened twice: with `GENERIC_WRITE` (the handle used for sending) and with `GENERIC_READ` (stored at `5e4a10`).
- Hotplug: on `WM_DEVICECHANGE` with `DBT_DEVICEARRIVAL`/`DBT_DEVICEREMOVECOMPLETE` and devtype 5 (DEVICEINTERFACE), the USB port is reopened or closed automatically.
- macOS: use IOKit USB bulk-OUT on the printer interface (class 7). Filter on the same VIDs or on any class-7 device.

### 1.4 NET (connect @419310)
- TCP to the Printer IP (edit `ctl 1011`) on port **9100** (`DAT_5e4004`).
  - The connect is non-blocking, followed by `select` with a timeout equal to the ComSet "timeout" value (1–30 s, default 1).
  - Socket options: `SO_KEEPALIVE` and `SIO_KEEPALIVE_VALS` (on=1, time=2000 ms, interval=100 ms).
  - Up to 3 attempts, 500 ms apart. The ARP entry for the IP is deleted between attempts.
- **Every `send()` in NET mode closes and reopens the socket.** Each call is one TCP connection.
- Admin port **4000** (`DAT_5e40b4`) carries the "Set IP" and "New ID" commands (§2.3).
- The socket global is `DAT_005de010`. Several image downloads call `closesocket` (`@4192e0`) before and after sending, so the image goes over a fresh connection.
- Replies: the app reads nothing back from the printer, except NetMonitor (§3.11, port 4000 status) and AutoIp (§3.12, UDP 9000).

---

## 2. Main window (dialog 102, `CJSPRINTDlg`, message map @5874f0, OnInitDialog @4147e0, DDX @412be0)

Constructor defaults: Rep = 1, port = NET(3), printer type = 80(2), cycle = 500 ms, language = Chinese(1).

Anti-tamper check @413720: if the window title is not exactly `POS Printer test V3.5`, the dialog closes itself. The rebuild does not need this.

Timer 2 (1 s) writes the current time `%Y-%m-%d %H:%M:%S` into static `ctl 1152`. Timer 1 (5 s), armed after a print on LPT/COM, closes the ports.

### 2.0 Control map (main window, ZH from template / EN from @412fd0)
| ctl | Type | ZH | EN | Handler | Notes |
|---|---|---|---|---|---|
| 1000/1001/1002/1003 | radio | 并口/串口/USB/网口 | LPT/COM/USB/NET | @417de0/@417bf0/@417c80/@417c40 | port select |
| 1004/1005/1006 | radio | POS-58/POS-76/POS-80 | same | @4140b0 | printer type 0/1/2 |
| 1007 | combo | (并口设置) | LPT Settings | CBN_SELCHANGE @418200 | LPT1.. |
| 1008 | combo | (串口设置) | COM Settings | @4180f0 | COM1..COM255 |
| 1009 | combo | | | @417fc0 | baud |
| 1021 | combo | | | @417cc0 | flow control |
| 1010 | IP | 本机IP: | Local IP: | | |
| 1011 | IP | 打印机IP: | Printer IP: | | |
| 1012 | IP | 新的IP地址: | New IP: | | |
| 1013 | IP | 新的ID地址; | New ID: | | 4 bytes |
| 1014 | button | 刷新 | Refresh | @4146f0 | |
| 1015 | button | 连接测试 | Connect | @4140d0 | |
| 1016 | button | 设置IP | Set New IP | @4141a0 | |
| 1017 | button | 设置ID | New ID | @413e20 | |
| 1018 | button | Ping | Ping | @417af0 | |
| 1022 | button | 自动设置IP | Auto Set Ip | @413d70 | dialog 204 |
| 1067 | button | 网络监控 | NetMonitor | @413b40 | dialog 191 |
| 1029 / 1032 | button | DHCP开启 / DHCP关闭 | DHCP Open / DHCP Close | @413cd0 / @413d20 | |
| 1213 | static | (设置ID后四位) | (Set last four ID) | | |
| 1215 | check | NO. | NO. | (DDX) | number prefix |
| 1020 + 1023 | edit + spin | 次数: | Rep: | UDN_DELTAPOS @417e30 | min 1, member +0x154 |
| 1024 | check | HEX | HEX | @413eb0 | hex view toggle |
| 1025 | button | 清空 | Clear | @417d70 | |
| 1081 | check | 自动发送 | AutoSend | @413e40 | |
| 1082 | edit | 周期: … ms | Cyc | | 1–65535, default 500 |
| 1084 | check | CutPaper | CutPaper | @413e80 | AutoSend payload = cut |
| 1226 | tab | "  1" "  2" "  3" | same | TCN_SELCHANGING @414eb0 / TCN_SELCHANGE @414f40 | |
| 1019 | edit | (content) | | WM_DROPFILES @410d50 | initial text: "欢迎使用专业POS票据打印机公司生产的针打，热敏系列打印机!\r\n" / "Welcome to use the impact and thermal printer manufactured by professional POS receipt printer company!\r\n" |
| 1031 | button | 发送 | Print | @414670 | |
| 1027 | button | 切纸 | Cut Paper | @413de0 | |
| 1026 | button | 开钱箱 | Open cash drawer | @413bd0 | |
| 1028 | button | 繁体测试 | Traditional | @413870 | |
| 1083 | button | 驱动打印测试 | Driver Print | @413ad0 | dialog 180 |
| 1086 | button | 打印自检页 | Print self test page | @413a50 | |
| 1087 | button | 恢复出厂设置 | Restore factory | @413a90 | |
| 1030 | button | 高级 | Advanced | @413c60 | dialog 140 |
| 1069 | button | English | 中文 | @413a30 | toggles language |
| 1085 | check (8×8, unlabeled) | | | (DDX) | append timestamp |
| 1152 | static | clock | | timer 2 | |
| 1105 | edit | status line | | | messages |
| 1147/1148 | static | logo / "POS printer Technology" | "POS printer test tool V3.5" | no-op | |

Menu bar: menu 130 (ZH), menu 145 (EN), swapped with the language.

| id | ZH | EN | Handler | Action |
|---|---|---|---|---|
| 32794 | 新建 Ctrl+N | New | @417380 | clear content |
| 32801 | 打开… Ctrl+O | Open… | @4173a0 | load .txt (CP_ACP) into content |
| 32849 | 全选 Ctrl+A | (ZH menu only) | @417ab0 | select all in content |
| 32795 | 保存 Ctrl+S | Save | @417720 | save .txt |
| 32796 | 另存为… | Save As… | @417910 | save .txt as |
| 32804 | 关闭 | Close | @4172a0 | close current file (clear path and content) |
| 32802 | 打印… Ctrl+P | Print… | @414670 | same as Print 1031 |
| 32799 | 退出 | Exit | @414ce0 | close app |
| 32835 | 端口设置 | Com Settings | @414c50 | dialog 132 |
| 32841 | 黑标设置 | BlackMark | @413800 | dialog 181 |
| 32845 / 32844 | 网络设置 | Net Settings | @406fb0 | dialog 186 |
| 32800 | Logo下载 Ctrl+L | Logo Down | @417310 | dialog 141 |
| 32839 / 32840 | English / 中文 | same | @414ba0 / @414b80 | set language 0 / 1 |
| 32785 | Printer 帮助 | Printer Help | none | no handler (MFC greys it out) |
| 32838 | 关于 Printer | About Printer | @414bc0 | dialog 100 |

### 2.1 Port and printer selection
- Port radios `ctl 1000` LPT, `1001` COM, `1002` USB, `1003` NET set `DAT_5de018`.
- Enabling rules:
  - LPT enables combo 1007.
  - COM enables 1008, 1009 and 1021.
  - NET enables the IP edits and the network buttons.
- Printer-type radios `ctl 1004` = POS-58 (0), `1005` = POS-76 (1), `1006` = POS-80 (2).
- The rebuild should present the same port choices: USB, Serial (/dev/cu.*), Network. LPT has no macOS equivalent; show it disabled or omit it.

### 2.2 Printer commands (exact bytes, sent on the current port)
| ctl | Caption (EN / ZH) | Bytes | Conf |
|---|---|---|---|
| 1027 | Cut / 切纸 | `1D 56 42 00 0A 0A 00` | E |
| 1026 | Cash drawer / 开钱箱 | `1B 70 00 1E FF 00` | E |
| 1086 | Self test / 自检 | `1F 1B 1F 67 00` | E |
| 1087 | Factory reset / 恢复出厂 | `1F 1B 1F 11 11 00` | E |
| 1029 | DHCP Open | `1F 1B 1F 91 00 49 FA 01 5A C0 A8 7B 64 FF FF FF 00 C0 A8 7B 01` | E |
| 1032 | DHCP Close | `1F 1B 1F 91 00 49 FA 00 5A C0 A8 7B 64 FF FF FF 00 C0 A8 7B 01` | E |
| 1028 | Traditional (Big5) sample | Raw contents of `Text_Sample/Traditional_{58,76,80}.jsp` (by printer type), then `1D 56 42 00 0A 0A 00` | D |

### 2.3 Network configuration (main window)
Fields:
- Local IP (`ctl 1010`), filled by Refresh 1014 with `gethostbyname(gethostname())`.
- Printer IP (`ctl 1011`), default `192.168.123.100` (`[Printer Address] IP`).
- New IP (`ctl 1012`).
- New ID (`ctl 1013`, 4 bytes b0..b3; static 1213 says "Set last four ID").

**Set New IP (`ctl 1016`):**
- Port ≠ NET: send `1F 1B 1F 91 00 49 50 n0 n1 n2 n3` on the current port, where n0..n3 are the New IP octets. Conf E.
- Port = NET: send `1F 1B 1F 22 n0 n1 n2 n3` to PrinterIP:4000. Conf D.
  - If the PC's first three octets differ from the printer's, the app uses WMI `Win32_NetworkAdapterConfiguration.EnableStatic` to set the PC NIC to `a.b.c.253/255.255.255.0`, gateway `192.168.1.1` (a.b.c = the printer subnet). It waits 5 s, sends the command, then restores the NIC.
  - **For macOS, do not reproduce the NIC change. Report the subnet mismatch instead.**
- On success, the Printer IP field becomes the New IP.

**New ID (`ctl 1017`):**
- Port = NET: `1F 1B 1F 33 b0 b1 b2 b3 00` to :4000. Conf D.
- Port ≠ NET: the code builds `1F 1B 1F 91 00 49 44 00 77 b0..b3`, then hits `__report_rangecheckfailure`, so the original app aborts. The rebuild may send the built bytes. Conf D/I.

**Other network controls:**
- Connect `ctl 1015`: tries the TCP connect and shows "Connection successful" / "Connection fails".
- Ping `ctl 1018`: runs `ping.exe -t <printerIP>` (rebuild: run ping in a sheet).
- NetMonitor `ctl 1067`: modeless dialog 191.
- AutoSetIP `ctl 1022`: dialog 204.

### 2.4 Text send area
Content: multi-line edit `ctl 1019`, a CDropEdit that accepts dropped files. Tab control `ctl 1226` has 3 tabs ("  1", "  2", "  3"), each with its own content buffer and HEX flag.

**Print `ctl 1031`:**
- Empty content gives "The input data is empty!" / 输入数据为空.
- Text mode: `WideCharToMultiByte(codepage)`, where codepage = the InputBox code page (global `5e4030`, default 936, `[CodePage Select] CodePage`).
- HEX mode (`ctl 1024` checked): parser @41d690.
  - Separators are space, CR and LF.
  - Pair scan: from each non-separator character, two characters make a byte; a character followed by a separator or the end of the text is a byte on its own. So `1B40` is `1B 40` and `123` is `12 03`.
  - Invalid input gives "Hexadecimal character input Error！" / 十六进制字符输入有误！.
- Repeat count = edit `ctl 1020` with spin `ctl 1023` (min 1).
- NO. checkbox `ctl 1215`: prefixes each copy with `No.%d\r\n`.
- Timestamp checkbox `ctl 1085`: appends "\r\n<date>\r\n" encoded as UTF-16 (a bug). The rebuild should encode it in the code page.

**AutoSend `ctl 1081` (thread @402860):**
- Unchecking 1081 stops the thread. Payload = content converted with CP_ACP, or the parsed hex.
- If CutPaper `ctl 1084` is checked, the payload is just `1D 56 01 0A 0A`.
- Sleeps the cycle time (`ctl 1082`, 1–65535 ms, default 500) between sends. Print is disabled while the thread runs.
- Status: "The number of sent: %d,sended bytes:%d"; on exit "Automatic sending thread was exit！".

**Other edit-area controls:**
- HEX toggle `ctl 1024`: converts the content to ` %02X` text (fixed CP936) and back.
- Clear `ctl 1025`: clears the content and the counter.

### 2.5 Other main-window buttons and menus
- Advanced `ctl 1030` → dialog 140.
- Driver Print `ctl 1083` → dialog 180.
- English/中文 `ctl 1069`: toggles the language; menus 32839/32840 do the same.
- Menus:
  - File 32794–32804: New, Open, Save and Save As of `.txt` files, using CP_ACP.
  - Port settings 32835 → dialog 132.
  - BlackMark 32841 → dialog 181.
  - Net 32844/32845 → dialog 186.
  - Logo 32800 → dialog 141.
  - About 32838 → dialog 100.
  - Select all 32849.

---

## 3. Sub-dialogs

### 3.1 Advanced (dialog 140, `CCAdvencedDialog`, map @580880, init @407f10)
Defaults:
- 1007 = index 5
- 1010 = 0
- 1011 = 128 (the list is "1".."255"; item text = index+1)
- 1008 = NORMAL
- 1012 = OFF
- 1009 and 1013 = index 11
- 1020 = 19200
- 1023 = 0
- 1043 = 72mm
- 1045 = 0
- 1047 = 4
- 1049 = 0
- 1055 = 0
- 1057 = ON

Combo 1022 lists Windows code pages ("37 - …" through "65006 - …"). Combo 1023 lists printer code pages ("0:PC437(Europe)" … "255:(Thai)").

| ctl | Function | Bytes | Conf |
|---|---|---|---|
| 1014 | P76 Set Delta (combo 1007, 0..15) | `02 04 80 {i} 00` | E |
| 1015 | P76 Print H | `02 03 80 00` | E |
| 1016 | P76 density (1008: 0 NORMAL/1/2) | `1F 1B 1F 60 04 05 06 {33,55,77} 0A 00` | E |
| 1025 | Buzzer (1012 ON/OFF) | `1F 1B 1F 42 65 65 70 {08 ON / 06 OFF} 0A 00` | E |
| 1017 | Set printer code page | `1F 1B 1F FF {n} 0A 00` (n = atoi of the 1023 text) | E |
| 1018 | Print code page table | `1B 4D 01` + BLOCK + `1B 4D 00` + BLOCK, where BLOCK = `0D 0A 1B 40 1C 2E 1B 21 00` + `80..FF` + `00 00 00 00 00 0A 1B 40 1D 56 41 48 1C 26 00` | E |
| 1027 | Paper sensor sensitivity | `1F 1B 1F 83 04 05 06 30 {idx+1}`; if SensH is checked, also `1F 1B 1F 83 04 05 06 31 {idx2+1}` | E |
| 1035 | Serial baud (1020 index) | `1F 1B 1F BE {i} 0A 00` | E |
| 1033 | USB as printer class | `1F 1B 1F B8 13 14 00 00` | E |
| 1034 | USB as virtual COM | `1F 1B 1F B8 13 14 01 00` | E |
| 1052 | Fixed USB serial number | `1F 1B 1F FB 01 02 01` | E |
| 1053 | Random USB serial number | `1F 1B 1F FB 01 02 00` | E |
| 1039 | Cut with beep (combo 1021) | `1F 1B 1F E0 13 14 {01/00} 04 02 03` | E |
| 1042 | Paper width (1043: 48,52,56,64,68,72,76,80 mm) | `1F 1B 1F E1 13 14 {03,04,05,06,07,00,01,02}` | E |
| 1044 | Close-lid action (1045) | `1F 1B 1F FC 01 02 {i}` | E |
| 1046 | Density (1047, levels 1..8) | `1F 1B 1F 13 14 {i+1}` | E |
| 1048 | Paper-low alarm (1049 mode; edits 1050 take, 1051 alarm) | `1F 1B 1F A0 {mode} {takeHi} {takeLo} {alarmHi} {alarmLo}` | E |
| 1054 | Font/language (1055) | `1F 1B 1F 46 4F 4E 54 {i}` | E |
| 1056 | Replay (1057 ON/OFF) | `1F 1B 1F F4 11 22 33 {55 ON / 33 OFF}` | E |
| 1067 | Barcode test | see below | E |
| 1037 | Data send: open a `.bin` file and send it raw | file bytes | D |
| 1036 / 1038 | 80BM / 76BM | open dialog 181; 76BM sets the 76 flag | D |
| 1058 | Queuing | dialog 210 | D |
| 1041 | Paper saving | dialog 208 | D |
| 1083 | NV logo 1C 70 | dialog 141 | D |
| 1084 | NV logo 1D 28 | dialog 197 | D |
| 1085 (hidden) | 1D 76 raster | dialog 205 | D |
| 1026 | 2D barcode | dialog 182 | D |
| 1028 / 1029 / 1030 | P76E / P58 / P80 DIP | dialogs 185 / 188 / 189 | D |
| 1031 | Net settings | dialog 186 | D |
| 1032 | Bluetooth | dialog 187 | D |

**Barcode test (1067):**
- Bytes: `1B 40 1B 61 01 1D 48 00 1D 77 {03|02 for CODABAR} 1D 68 {h} 1D 6B {t} {len} {data} "{NAME} {data}" 0A 0A 1B 40 00`.
- t runs from `41` to `49` for UPC_A, UPC_E, EAN13, EAN8, CODE39, ITF, CODABAR, CODE93, CODE128.
- h = the height combo **index** (the item text shows index+1, so the byte is one less than the text).
- Data per symbology:
  - UPC_A "01234567890"
  - UPC_E "01234567890" (HRI label "UPC_E 01234505", as stored at 0x581630 + @4075b0; an earlier draft said "0123450")
  - EAN13 "012345678901"
  - EAN8 "0123456"
  - CODE39 "0123456"
  - ITF "0123456789"
  - CODABAR "B1234567890B"
  - CODE93 "0123456789"
  - CODE128 "{B01234567"

### 3.2 Black mark (dialog 181, `CBlackMark`, map @57f8c8, init @4050c0)
INI-backed fields (`[SET]`):
- BLMLCUT (cut offset mm, 0–1000, default 20)
- BLMPRTCUT (print start mm, default 20)
- BLMMAX (50–500, default 300)
- BLMWITCH (3–30, default 10)

Direction radio `ctl 1000`: 0 = feed direction, 1 = back direction.

| ctl | Function | Bytes | Conf |
|---|---|---|---|
| 1023 | Black mark ON | `1F 1B 1F 80 04 05 06 44` | E |
| 1014 | Black mark OFF | `1F 1B 1F 80 04 05 06 66 00` | E |
| 1067 | Max length | `1F 1B 1F 81 04 05 06 {lo} {hi} 00` (value = mm×8, little-endian) | E |
| 1025 | Max width | `1F 1B 1F 82 04 05 06 {lo} {hi} 00` | E |
| 1015 | Cut offset | `1D 28 46 04 00 02 {dir} {nL} {nH} 00` | E |
| 1018 | Print-start offset | `1D 28 46 04 00 01 {dir} {nL} {nH} 00` | E |
| 1017 | Feed to next print (test) | `1D 0C` + GBK "下一个打印在此处！\n" padded to 42 bytes + "距切撕纸处 %d mm\n" padded to 40 bytes | E |
| 1016 | Feed to next cut (test) | "走纸到下一个切纸位置处切纸测试\n" padded to 40 + "距黑标(进纸|退纸方向)处 %d mm\n" padded to 40 + `0A 1D 56 01` | E |
| 1083 | Print ticket (test) | `1D 0C` + 50-byte line "从此处位置开始打印,距切撕纸处 %d mm\n" + 50-byte line "切纸位置: 距黑标(…方向)处 %d mm\n" + `1D 56 30` | E |

How n is computed:
- POS-58/80: n = mm×8.
- 76 flag (opened via 76BM):
  - Cut offset: n = (int)((45−L)/0.176) if L ≤ 45, else (int)((MAX−L+45)/0.176).
  - Print-start: n = (int)((P+20)/0.176).
  - The divisor is the double at 0x580118 (0.176). The 76BM lines of `emu_blackmark.txt` agree: cut offset 20 → `8E 00`, print start 20 → `E3 00`, cut offset 60 with MAX 300 → `53 06`.
- Bug: the high byte of print-start has the high byte of the last cut-offset value added.

Messages: "Open/Close Black Mark successful!/failed!", "Set successful!/Set failed!".

### 3.3 NV logo, FS p / FS q (dialog 141 "old Nvlogo cmd(1c 70)", `CLogoDialog`, map @588d68, init @416260)
Controls:
- Preview static 1106 (resized to the bitmap)
- Open 1014 @416090
- Download 1015 @416c50 → @416820
- Print 1016 @416ca0
- Clear 1017 @416ba0
- Mode radios 1004 原始/Normal, 1005 倍宽/Double width, 1006 倍高/Double height, 1039 倍高倍宽/Double width+height
- Cut-after-print checkbox 1024
- Status edit 1107
- Multi-logo 1020 → dialog 203
- Hidden 1247 "保存位图数据" (no handler, `guard_check_icall` no-op)
- Hidden radio 1000 "Bin"

**Open:**
- File dialog filtered to `Bmp Files(*.bmp)`, title "Open File".
- Loaded with `LoadImageW(LR_LOADFROMFILE|LR_CREATEDIBSECTION)`. A failure gives "Load Bitmap Fail!" / 加载位图失败.
- The status line shows "BMP: <path>  Width：%d  Height：%d  Size(bytes)：%d", where size = ceil8(h)/8 × w.

**Image conversion, shared by all logo and raster functions:**
- The image is reloaded with GDI+ (`GdipCreateBitmapFromFile`) and read with `GetPixel`.
- A pixel is black when the COLORREF (0x00BBGGRR as an integer) is **< 8,000,000** (0x7A1200). In practice that tests the blue channel, so a pixel is black when B < 0x7A (or B = 0x7A and G,R small).
- Bit 7 (MSB) is the first pixel.

**Download (1015, @416820), FS q with one image:**
- Header: `1C 71 01 {xL} {xH} {yL} {yH}`, where x = ceil8(w)/8 (x×8 dots) and y = ceil8(h)/8.
- Data, column-major:
  - For each column 0..w−1 (outer loop), take ceil8(h)/8 bytes going down.
  - Each byte covers 8 vertical pixels, MSB at the top.
  - Padding columns from w to ceil8(w) are 00.
- Trailer: `00 00 00`.
- Total length = 7 + ceil8(w)×ceil8(h)/8 + 3.
- The socket is closed before and after the send. After the send: Sleep 200, then 700.
- Without a bitmap: "Please open the bitmap!" / 请先打开位图.
- The ZH status string mentions a 32 KB max size, but no check is enforced.
- Conf D.

**Print (1016):**
- `1B 40 1B 61 01 1D 54 1C 70 01 {30+m} 1B 40 00`, where m = mode radio (0 normal, 1 double width, 2 double height, 3 both).
- Then `0A 0A 0A 0A 0A 0A 00`.
- If cut-after-print is checked, then `1D 56 {cutm} 00 0A 0A 00`, where cutm = `DAT_005de034`.
  - `DAT_005de034` is initialised to 01 and has no writer, so the cut is `1D 56 01 00 0A 0A 00`.
- Conf E.

**Clear (1017):** `1C 71 01 01 00 01 00 00 00 00 00 00 00 00 00`. This overwrites NV with a blank 8×8 logo. Conf E.

### 3.4 NV logo, GS ( L / GS 8 L (dialog 197 "New Nvlogo cmd(1d 28)", `CDlgNvlogo2`, map @585df0, init @40fad0)
Controls:
- Same layout as 141.
- Key-code edits kc1 `ctl 1217` and kc2 `ctl 1218`, both default 0x20 (stored as the numeric value).
- Hidden radios 32846 横向取数 / 32847 纵向取数 (no effect found).
- Clear all `ctl 1227`.

Init status text: "Status Bar: Real-time display of bitmap print status!".

Validation: kc1 must be 32 ≤ kc1 ≤ 126, else "kc1 must be >=32，and <127" / "kc1要>=32，<127". kc2 is not validated.

| ctl | Function | Bytes | Conf |
|---|---|---|---|
| 1014 | Open bmp (@40f5f0) | as in 141, initial dir `\Logo_Sample` | D |
| 1015 | Download (@40f790 → @40ef60) | `1D 38 4C {p1 p2 p3 p4} 30 43 30 {kc1} {kc2} 01 {xL xH} {yL yH} 31 {data}` | D |
| 1016 | Print (@40f840) | `1B 40 1B 61 01 1D 54 1D 28 4C 06 00 30 45 {kc1} {kc2} {sx} {sy}`, then `0A×6 00`, then optional cut `1D 56 01 00 0A 0A 00` | D |
| 1017 | Clear one (@40fa00) | `1D 28 4C 04 00 30 42 {kc1} {kc2}` | D |
| 1227 | Clear all (@40f550) | `1D 28 4C 05 00 30 41 43 4C 52` | D |

Download (1015) details:
- x = ceil8(w) **in dots** (little-endian 16-bit); y = h in dots.
- Data is row-major: for each row 0..h−1, ceil8(w)/8 bytes, MSB on the left.
- p = h×ceil8(w)/8 + 9, as a 32-bit little-endian value. **This is 2 less than the ESC/POS definition, which is k+11.** The original app sends exactly this. A rebuild should send the original value only if strict compatibility is wanted; flagged as an unknown.
- The download buffer is allocated with ceil8(h) rows + 10 bytes, while 18 + h×w8/8 bytes are written. That is a heap overflow when h is a multiple of 8 (bug, not to be replicated).

Print (1016) details: (sx, sy) = (1,1) normal, (2,1) double width, (1,2) double height, (2,2) both.

Messages: "Print Bitmap command  send successful", "Clear success!" / "Clear failure!".

### 3.5 Multi-logo download (dialog 203 "multNvlogoDown", `CDlgMultFlashDown`, map @585910)
Controls:
- Six path edits: 1229, 1231, 1234, 1237, 1240, 1243.
- Their "..." browse buttons: 1230, 1232, 1235, 1238, 1241, 1244 (@40e2e0…@40e560, bmp file dialog).
- Labels (runtime): "The First bmp" … "The Sixth bmp".
- Download 1246 (also 1015) → @40e270 → @40dcb0.

Bytes:
- Header `1C 71 {n}` (3 bytes, conf D, disassembly `push 3` at 0x40de44), where n = the number of non-empty paths.
- Then, for each non-empty path in order (@40d910): `{xL xH yL yH}` + column-major data, exactly as in the 141 download, with no trailer.
- Sleep 200 after each image.

Errors:
- "please select a picture!" (no paths)
- "The bitmap path is empty!"
- "file is not exist!"
- Success: "download suceess" (sic).

### 3.6 Raster print, GS v 0 (dialog 205 "1D 76 print", `CDlg1d76`, map @584ae8; reachable only from hidden Advanced button 1085)
Controls:
- Open 1259 @40b9b0 (initial dir `\Logo_Sample`).
- Print 1261 @40bb50 → @40bf00.
- Width combo 1263 with 4 options:

| Option | Dots |
|---|---|
| `58(48mm/384dot)` | 384 |
| `80(64mm/512dot)` | 512 |
| `80(72mm/576dot)` | 576 |
| `80(80mm/640dot)` | 640 |

- Note static 1264: "*请选择好打印机的打印宽度，图片的打印宽度必须等于或大于打印机的宽度才能打印出来".

Bytes: `1D 76 30 00 {xL xH} {yL yH} {data}`. Conf D.
- x = ceil(w/8) bytes, y = h dots.
- Data is row-major, MSB on the left, same threshold as §3.3.
- **The whole bitmap is sent.** The selected width is only used as a minimum check.

Errors:
- No selection: "Please Select Printer`s PrintWidth!"
- Width lower than selected: "Bitmap`s width is lower than Printer`s PrintWidth !"
- Index > 3: "Printer`s PrintWidth is Wrong!"

### 3.7 2D barcode / QR (dialog 182 "two dimensional barcode test", `CBarCodeDialog`, map @57f400, init @403cb0)
Controls:
- ECC combo `ctl 1007`: 7%, 15%, 25%, 30%. Default index 0 (@404220).
- Scale combo `ctl 1008`: 1..16. Default index 6, i.e. "7".
- Data edit `ctl 1020`: multi-line. Initial text "Welcome pos test".
- Cut checkbox `ctl 1024` 切纸 (@403c40).
- Buttons:
  - Back `ctl 1014` 返回 (@4039e0 → WM_CLOSE)
  - Clear `ctl 1016` 清空 (@4039f0, empties the text)
  - Generate `ctl 1017` 生成 (@403c60 → @4030d0)
  - Send `ctl 1015` 发送数据 (@403a10)
- Preview static `ctl 1176` (hidden in the template, shown by STM_SETIMAGE).

**Generate / preview (1017; also EN_CHANGE of 1020 via @403c70; also run at init):**
- Writes `[QR] ECCLevel` (the combo text, e.g. "25%") and `[QR] Scale` to Printer.ini, then reads them back for the DLL with fallbacks "25%" and "2". The fallbacks never apply in practice: the combos start at 7% and 7, and Generate runs at init, so the first write is "7%" / "7" (the supplied Printer.ini has exactly those).
- Writes the text, converted with CP_THREAD_ACP, to `temp.txt`.
- Calls `EnCodeQr.dll!SetQrConFile(ini)` and `EnQrText(text, …)`, which produce `TempQr.bmp`, then shows it in the preview.
- If the DLL result is not the expected string: "can't create bitmap" / 不能生成位图.
- **Preview only, nothing is sent.** Rebuild: render the QR locally (CoreImage `CIQRCodeGenerator`) with the same ECC and scale.

**Send (1015, @403a10), using the printer's native QR commands (GS ( k, "0x30" function form):**
1. `1B 40 0A 1D 28 6B 30 67 {s}`: module size; s = scale index + 1 (1..16).
2. `1D 28 6B 30 69 {e}`: ECC; e = 0x48/0x49/0x50/0x51 for 7/15/25/30% (combo index 0..3). Note: these are the bytes @403a10 writes (`CONCAT11(0x48…0x51)`), not the decimal 48…51 (0x30…0x33) of standard ESC/POS fn 69; the rebuild sends the original's bytes.
3. `1D 28 6B 30 80 {lenL} {lenH} {data…} 00`: store the data. Data = text in CP_THREAD_ACP (Windows code page 3); len = strlen + 1, so the length counts a trailing NUL, which is sent.
4. Print:
   - Cut unchecked: `1D 28 6B 30 81 1B 4A C8` (print, then feed 200/180 in).
   - Cut checked: `1D 28 6B 30 81 1B 4A FA 1D 56 01` (print, feed 250, full cut).

- Empty text: "The input data is empty!".
- Conf D: all constants read from the immediates in @403a10.

### 3.8 DIP-switch dialogs (sent as `1F 1B 1F BF {sw} 00`, 6 bytes; the value is also stored in `[SET]`)
Each radio pair writes 0 for the first radio and 1 for the second, unless noted. Set button `ctl 1014`. Init decodes the INI byte back into the radios. Conf D.

**P76E (dialog 185, `CDIPsetDialog`, map @584648, Set @40a190, init @40a450, INI `P76ESW`)**

| bit | Group (ZH caption) | Radios: value 0 / value 1 |
|---|---|---|
| 0 | 黑标模式 Black mark mode | 1000 OFF / 1001 ON |
| 1 | 切刀选择 Cutter select | 1002 OFF / 1003 ON |
| 2 | 切刀模式 Cutter mode | 1004 Partial / 1005 Full |
| 3 | 单向选择 Unidirectional | 1006 OFF / 1039 ON |
| 4 | 双字节代码 Double-byte code | 1040 **ON → 0** / 1041 **OFF → 1** (inverted) |
| 5 | — | always 0 |
| 6 | 纸宽58MM选择 58 mm paper | 1042 OFF / 1043 ON |
| 7 | 每行打印字符数 Chars per line | bit6=0: 1044 40/33CPL → 1, 1045 42/35CPL → 0. bit6=1: 1046 30/25CPL → 1, 1047 33/27CPL → 0 |

- Bit 7 follows the decoder in init @40a450.
- The Set encoder for bit 7 is buggy (it mixes the DDX_Radio index with per-radio members). Use the decoder mapping above. Conf I.

**P58 (dialog 188, `CP58DipSetting`, map @58a0b0, Set @41ade0, init @41af80, INI `P58SW`)**

| bit | Group | 0 / 1 |
|---|---|---|
| 0 | Select cutter | 1000 OFF / 1001 ON |
| 2 | Cutter mode | 1002 Partial / 1003 Full |
| 5 | Print density | 1004 Light / 1005 Dark |
| 6 | Select beeper | 1006 No / 1039 Yes |
| 7 | Cutter with drawer | 1040 No / 1041 Yes |

Bits 1, 3 and 4 are always 0.

**P80 (dialog 189, `CP80DIPSetting`, map @58a3e8, Set @41b2e0, init @41b530, INI `P80SW`)**

| bit | Group | 0 / 1 |
|---|---|---|
| 0 | Select cutter | 1000 **YES → 0** / 1001 **NO → 1** |
| 1 | Select beeper | 1002 NO / 1003 YES |
| 2 | Print density | 1004 Set(1-8) / 1005 default |
| 3 | Chinese mode | 1006 **YES → 0** / 1039 **NO → 1** |
| 4 | Character per line (FontA/B) | 1040 48/64 / 1041 42/56 |
| 5 | Cutter with drawer | 1042 NO / 1043 YES |
| 7..6 | Serial baudrate, combo `ctl 1020` | 9600 → `01`, 19200 → `00`, 38400 → `11`, 115200 → `10` (bits 7..6) |

### 3.9 Net Settings (dialog 186, `CNetSetting`, map @589a08, init @41a310, DDX @419870)
Opened from Advanced 1031 and from menus 32844/32845. Commands go over the **current port**, not port 4000.

Fields:

| ctl | ZH label | Value | INI `[NET]` key and default |
|---|---|---|---|
| 1187 | IP地址 | IP address (SysIPAddress32) | `IPADDR`, "192.168.123.100" |
| 1188 | 子网掩码 | Mask | `MASK`, "255.255.255.0" |
| 1189 | 默认网关 | Gateway | `GATE`, "192.168.123.1" |
| 1194 | — | SSID | `SSID`, "Printer001" |
| 1021 | WIFI密码 | WiFi key | `KEY`, "Printer001" |
| 1195 | 加密类型 | Key-type combo | `KEYT`, 6 |
| 1199 | WIFI CMD | Editable combo | — |

Key-type combo 1195 options:

| Index | Type |
|---|---|
| 0 | NULL |
| 1 | WEP64 |
| 2 | WEP128 |
| 3 | WPA_AES_PSK |
| 4 | WPA_TKIP_PSK |
| 5 | WPA_TKIP_AES_PSK |
| 6 | WPA2_AES_PSK (default) |
| 7 | WPA2_TKIP |
| 8 | WPA2_TKIP_AES_PSK |
| 9 | WPA_WPA2_MixedMode |

WIFI CMD combo 1199 preset items: `AT+SIP=1,192.168.2.106`, `AT+LAP=OCPP-C581,123456789,192.168.2.1`, `AT+SIP=0`.

In the bytes below, ip4, mask4 and gw4 are the four octets in display order (a.b.c.d). Strings are converted with CP_THREAD_ACP.

| ctl | Caption | Bytes | Conf |
|---|---|---|---|
| 1190 | 设置IP Set IP | `1F 1B 1F 22 {ip4}` | D |
| 1191 | 设置掩码 Set mask | `1F 1B 1F B0 {mask4}` | D |
| 1192 | 设置网关 Set gateway | `1F 1B 1F B1 {gw4}` | D |
| 1193 | 同时设置以上三项 Set all three | `1F 1B 1F B2 {ip4} {mask4} {gw4}`; also saves IPADDR/MASK/GATE | D |
| 1022 | WIFI设置以上内容 WiFi set | `1F 1B 1F B3 {keytype} {SSID} 00 {KEY} 00`; also saves SSID/KEY/KEYT | D |
| 1196 | 全部设置 Set all | `1F 1B 1F B4 {ip4} {mask4} {gw4} {keytype} {SSID} 00 {KEY} 00`; saves all six keys | D |
| 1023 | CMD Set | `1F 1B 1F 00 00 01 AA 22 {cmd} 22` (cmd wrapped in `"`) | D |
| 1197 | 返回 Back | closes the dialog | D |

CMD Set rejects commands shorter than 3 characters with "input cmd is too short!".

### 3.10 Bluetooth Settings (dialog 187, `BluetoothSetting`, map @580478, init @405770, DDX @405370, Set 1212 @405420)
Fields:
- BT NAME edit 1210, with enable checkbox 1025 (default checked). Default name from `[SET] BtName` = "Printer001".
- BT PINKEY edit 1211, with enable checkbox 1026 (default checked). Default from `[SET] BtPinKey` = "123456".
- BT USER COMMAND multi-line edit 1023, with enable checkbox 1024 (default unchecked).

Set sends one buffer (conf D):
```
1F 1B 1F 62 74 73 0D 0A  "AT+NAME"  [{name}  if 1025]
[0D 0A "AT+PIN" {pin}    if 1026]
[{user command raw}      if 1024]
0D 0A 0D 0A 00 00
```
Notes:
- "AT+NAME" is always sent, even when the name checkbox is off.
- The text is CP_THREAD_ACP.
- Nothing is written back to the INI.

### 3.11 Net Monitoring (dialog 191, `CNetMonitor`, map @589618, init @419280; modeless, opened by main ctl 1067)
LEDs are static controls 1093..1102 (index 0..9), each beside a label:

| idx | LED ctl | Label ZH | Label EN (meaning) |
|---|---|---|---|
| 0 | 1093 | 自动恢复错误 | Auto-recoverable error |
| 1 | 1094 | 不可恢复错误 | Unrecoverable error |
| 2 | 1095 | 打印机忙 | Busy |
| 3 | 1096 | 纸将尽 | Paper near end |
| 4 | 1097 | 钱箱开 | Drawer open |
| 5 | 1098 | 按键走纸 | Feed button |
| 6 | 1099 | 切纸 | Cutter |
| 7 | 1100 | 面盖开 | Cover open |
| 8 | 1101 | 缺纸 | Paper out |
| 9 | 1102 | 打印机在线 | Online |

LED images: `Bmp_Led\Red.bmp` (state 0), `Green.bmp` (1), `Black.bmp` (2).

Buttons:
- Start 1014 开启监控 (@418b00): starts the thread @418d60. If already running, shows "Network Monitoring is open!".
- Stop 1015 停止监控 (@418b90): sets all LEDs to black.
- Back 1016 返回 (@419220).

Monitor thread (conf D):
1. TCP connect on port **4000**, using the same connect routine as §1.4. The IP is the main-window Printer IP when the ComSet "默认/Default" checkbox 1024 is checked (the default, global `5de02c`=1). Otherwise it is the ComSet Monitor IP (ctl 1034).
2. If the connect fails, all LEDs go black; retry every 1 s.
3. Once connected, all LEDs go green. Status: "Network monitoring connection is successful, are monitoring!".
4. Loop:
   - Send `1B 76 00` (3 bytes).
   - Sleep 100 ms.
   - `recv` up to 20 bytes.
   - With data, take the first 4 bytes as status `S = b0<<24 | b1<<16 | b2<<8 | b3`, which is the ESC/POS ASB layout. Set all LEDs green, then LED4 red, then apply these rules:

| Condition | LED change |
|---|---|
| S & 0x00000C00 (b2 bits 2-3, paper end) | LED8 red |
| S & 0x00400000 (b1 bit 6) | LED0 red |
| S & 0x00200000 (b1 bit 5) | LED1 red |
| S & 0x40000000 (b0 bit 6, feed button) | LED5 red |
| S & 0x20000000 (b0 bit 5, cover open) | LED7 red |
| S & 0x04000000 (b0 bit 2, drawer pin) | LED4 green |
| S & 0x08000000 (b0 bit 3, offline) | LED9 red |

   - LEDs 2, 3 and 6 are never driven red.
   - After 5 consecutive empty or failed reads, the socket closes, LEDs 0..8 go black and LED9 red, and the thread reconnects.
5. Exit: "Network monitoring has quit!".

### 3.12 Auto Set IP (dialog 204 "自动获取IP", `CDlgAutoIp`, map @585240, init @40ca50, DDX @40c6a0; opened by main ctl 1022)
Controls:
- Search 1248
- Device list 1249 (shows MACs as `%02X-%02X-%02X-%02X-%02X-%02X`)
- IP 1253, Mask 1254, Gateway 1255
- DHCP checkbox 1256 (@40c9c0: checked disables the three IP fields)
- Port edit 1019
- Save 1250
- Hidden Test Print 1251

UDP discovery, all conf D:
- Socket: UDP, SO_BROADCAST, bound to local port **9000**. Packets go to `255.255.255.255:9000`.
- **Search** (1248, thread @40cd90; pressing again kills and restarts it):
  - Clears the list and sends the ASCII payload `XP0001FIND` (10 bytes).
  - Then loops on `recvfrom` (blocking, never ends by itself). It accepts datagrams of exactly **34** bytes whose first 11 bytes case-insensitively equal `XP0001FOUND`.
  - Reply layout:

| Offset | Content |
|---|---|
| 0..10 | `XP0001FOUND` |
| 11..16 | MAC |
| 17..18 | unknown (ignored) |
| 19..22 | IP |
| 23..26 | Mask |
| 27..30 | Gateway |
| 31..32 | Port (little-endian) |
| 33 | DHCP flag |

  - Entries are de-duplicated by MAC.
  - recvfrom error: "recv data error,socket err:%d".
- **Double-click on an entry** (@40ca70): fills IP, Mask, Gateway, DHCP and Port from the reply.
- **Save** (1250, @40cb90): for the selected entry, sends 33 bytes:

| Offset | Content |
|---|---|
| 0..9 | `XP0001SAVE` |
| 10..15 | MAC |
| 16..17 | **uninitialised stack bytes** in the original (bug); the rebuild should send `00 00` |
| 18..21 | IP |
| 22..25 | Mask |
| 26..29 | Gateway |
| 30..31 | `8C 23` (9100 little-endian, hard-coded; the Port edit is ignored) |
| 32 | DHCP checkbox (0/1) |

  - Nothing is sent when no entry is selected.
- **Test Print** (hidden 1251, @40d240): TCP connect to the IP in 1253 on port 9100 (0x238C), then sends "Welcome use Auto Set IP\n" (ZH variant in GBK).
  - Errors: "Network Socket create failed!", "Network connection failed!", "Network send data failed".

### 3.13 Paper saving (dialog 208 "Paper saving function setting", `DlgSettingSavePaper`, map @586410, init @4100c0)
Every command is `1F 1B 1F 00 0A {fn} {val}` (7 bytes, built from the global template at `5de000`). Conf D.

| Group (ZH / EN) | Radios | Apply button | fn | val |
|---|---|---|---|---|
| 票单顶部空白去除 / Delete blank line at the top | 1264 关闭 Off, 1265 打开 On | 1270 | 00 | 0/1 |
| 票单中间空白行压缩 / Scale-down the blank line at the middle | 1002–1005: 0/25/50/75% | 1271 | 01 | idx×25 (00, 19, 32, 4B) |
| 票单排版行间距压缩 / Scale-down the line space at the middle | 1006–1009 | 1272 | 02 | idx×25 |
| 票单条码高度压缩 / Scale-down the barcode height | 1010–1013 | 1273 | 03 | idx×25 |

The EN caption of every Apply button is "Apply to Printer". Defaults: the first radio of each group.

### 3.14 Queuing ticket (dialog 210 "Settings", `LineUpDialog`, map @588a70, init @415b70; Advanced 1058)
Controls:
- Initial value edit 1210 (初始值, integer, +0xd0).
- Date picker 1274 (时间).
- Copies combo 1007 (副本数): items "1", "2"; default index 0.
- Text edit 1023 (文本): default "PLEASE WAIT FOR YOUR SERVICE SOON".
- Set 1212 (设置): @415860.
- Queuing off 1213 (排队功能关闭): @415810.
- Hidden edit 1211.

**Set** sends one buffer (conf D; strings CP_THREAD_ACP):
```
1F 1B 1F 84 01 01 {nL} {nH} 01 {YY} {MM} {DD} 00     ; enable, n = initial value − 1 (LE16), date as BCD (YY = year−2000)
1F 1B 1F 84 05 {copies}                              ; copies = combo index + 1
1F 1B 1F 84 02                                        ; start of ticket template
1B 40 1B 21 08 1B 61 01 {text}
0A 0A 1D 21 66 "@cnt" 1B 4A FF 0A 1D 21 00 1B 21 20 "@date" 1B 4A FF 1B 4A 30 1D 56 00 "@end" 00 00 00 00
```
Total length = 73 + len(text). `@cnt`, `@date` and `@end` are printer-side placeholders.

**Queuing off** sends `1F 1B 1F 84 01 00 00 00 01 15 11 19 00` (13 bytes). Conf D.

### 3.15 Port settings (dialog 132 "Com Settings", `CComSetDialog`, map @584170, init @409d30; menu 32835)
Serial group 串口设置 (applied on the next COM open):
- Data bits combo 1010: 4/5/6/7/8 → `ByteSize = idx+4`. Default 8.
- Parity combo 1011: None/ODD/EVEN/MARK/SPACE → `Parity = idx` (Win32 NOPARITY..SPACEPARITY). Default None.
- Stop bits combo 1012: 1/1.5/2 → `StopBits` 0/1/2. Default 1.
- Lock checkbox 1051 (@409ba0): checked disables 1010/1011/1012.

Network group 网口设置:
- Connect timeout combo 1007: "1s".."30s" → global `5de024 = idx+1` seconds. Default 1 s. Used by the NET connect `select()`.
- Note 1137: "(当确认打印机已正确连接却连接失败时,可尝试加大超时,程序默认超时1s)" (if the printer is connected but the connect fails, try a longer timeout; the default is 1 s).
- Monitor IP 1034 (SysIPAddress32) and "默认/Default" checkbox 1024 (@409b50). Checked (default) uses the main Printer IP and disables 1034.

OK (1, @409c00) stores the values in globals and closes the dialog. Cancel (2) closes it. These values are **not** saved to Printer.ini. Conf D.

### 3.16 Driver Test (dialog 180, `CDriverTest`, map @586798, init @4108f0; main ctl 1083)
- Printer name static 1158 shows the default Windows printer at init.
- "..." 1014 (@4104b0) selects another printer and updates 1158.
- 打印机 / Printer 1015 (@410570): opens the system print dialog, then prints doc "Xpinter Driver test", one page per copy.
- 驱动打印测试 / Driver print test, OK 1 (@410740): prints doc "Driver Test" on the selected printer with no dialog.
- Both print 7 GDI text lines at x=0, one text height apart. The lines are always Chinese: "恭喜！", "如果正确打印该信息，", "则说明打印机的驱动已经正确安装!", "驱动测试完成!", then three lines of 3 spaces.
- This goes through the OS print spooler, not the raw transport. macOS: print the same text through `NSPrintOperation` or CUPS (`lp`) to the selected printer queue. Conf D.

### 3.17 About (dialog 100)
Icon, "POS Printer，V3.5", "Copyright (C) 2020 By Lee", OK button. Opened from menu 32838 and from the system menu "About".

---

## 4. Printer.ini (next to the exe; read @41cb00, written @41d0b0 on WM_DESTROY)
| Section | Key | Default | Meaning |
|---|---|---|---|
| Printer Address | IP | 192.168.123.100 | Printer IP (main ctl 1011) |
| Port Name | Com Name | "LPT1" (bug: swapped default) | Selected COM name |
| Port Name | Lpt Name | "COM1" (bug: swapped default) | Selected LPT name |
| Printer Set | Port Select | 3 | 0 LPT, 1 COM, 2 USB, 3 NET |
| Printer Set | Printer Select | 2 | 0 = 58, 1 = 76, 2 = 80 |
| Printer Set | BaudRate Select | 9600 | baud |
| Language Select | Language | 1 | 0 EN, 1 ZH |
| CodePage Select | CodePage | 936 | InputBox Windows code page |
| QR | ECCLevel / Scale | "7%" / "7" (combo text written by Generate at init; "25%" / "2" are only read-back fallbacks) | 2D dialog §3.7 |
| NET | IPADDR / MASK / GATE / SSID / KEY / KEYT | 192.168.123.100 / 255.255.255.0 / 192.168.123.1 / Printer001 / Printer001 / 6 | Net dialog §3.9 |
| SET | BtName / BtPinKey | Printer001 / 123456 | Bluetooth dialog |
| SET | P80SW / P58SW / P76ESW | 0 (signed int of the switch byte) | DIP switch dialogs §3.8 |
| SET | BLMPRTCUT / BLMLCUT / BLMWITCH / BLMMAX | 20 / 20 / 10 / 300 | Black mark |

---

## 5. Sample files (`input/…/POS Printer Test/`)
Decoded text: `artifacts/samples_decoded.txt`.
- `Text_Sample/Sample1.jsp`: ASCII receipt. `Sample.jsp`: empty. `Sample2.jsp`: GBK company text.
- `Text_Sample/Traditional_{58,76,80}.jsp`: raw ESC/POS with Big5 text; each ends `1D 56 20 1B 40`. Used by main ctl 1028.
- `BmpHexFile.txt`: hex text of `1B 40 1C 71 01 41 00 31 00` + 25,480 data bytes. That is FS q with one 520×392 logo, probably the output of the hidden "保存位图数据" button. Not used by the code paths.
- `TempQr.bmp`: 147×147 1-bit QR, produced by the external `EnCodeQr.dll` (not shipped; exports `EnQrText` and `SetQrConFile`).
- `temp.txt`: "Welcome pos test".
- Resource bitmaps: LED red/green/black (NetMonitor), POSLogo, title skin.

---

## 6. Function checklist

| # | Dlg | ctl | Function (EN caption) | Handler | Output / action | Spec § | Conf |
|---|---|---|---|---|---|---|---|
| 1 | 102 | 1000,1001,1002,1003 | Port select LPT/COM/USB/NET | @417de0,@417bf0,@417c80,@417c40 | selects transport, enables port controls | 1, 2.1 | D |
| 2 | 102 | 1004,1005,1006 | Printer type POS-58/76/80 | @4140b0 | type 0/1/2 (Traditional sample, 76 math) | 2.1 | D |
| 3 | 102 | 1007 | LPT port combo | @418200 | LPT name | 1.1 | D |
| 4 | 102 | 1008 | COM port combo | @4180f0 | COM1..255 | 1.2 | D |
| 5 | 102 | 1009 | Baud combo | @417fc0 | 1200..128000 | 1.2 | D |
| 6 | 102 | 1021 | Flow control combo | @417cc0 | None/XonXoff/RTS/RTS+XonXoff | 1.2 | D |
| 7 | 102 | 1014 | Refresh (local IP) | @4146f0 | gethostbyname(hostname) → 1010 | 2.3 | D |
| 8 | 102 | 1015 | Connect (test) | @4140d0 | TCP 9100 connect, message | 2.3 | D |
| 9 | 102 | 1016 | Set New IP | @4141a0 | non-NET `1F1B1F91 00 49 50 ip4`; NET `1F1B1F22 ip4` → :4000 | 2.3 | E/D |
| 10 | 102 | 1017 | New ID | @413e20 | NET `1F1B1F33 id4 00` → :4000 | 2.3 | D |
| 11 | 102 | 1018 | Ping | @417af0 | ping -t printer IP | 2.3 | D |
| 12 | 102 | 1022 | Auto Set Ip | @413d70 | opens 204 | 3.12 | D |
| 13 | 102 | 1067 | NetMonitor | @413b40 | opens 191 (modeless) | 3.11 | D |
| 14 | 102 | 1029 | DHCP Open | @413cd0 | `1F1B1F91 00 49 FA 01 …` | 2.2 | E |
| 15 | 102 | 1032 | DHCP Close | @413d20 | `1F1B1F91 00 49 FA 00 …` | 2.2 | E |
| 16 | 102 | 1031 | Print (send content) | @414670 | content in code page or hex, ×Rep | 2.4 | D |
| 17 | 102 | 1020,1023 | Rep count + spin | @417e30 | repeat count ≥1 | 2.4 | D |
| 18 | 102 | 1215 | NO. prefix | DDX | `No.%d\r\n` per copy | 2.4 | D |
| 19 | 102 | 1085 | Timestamp append (unlabelled) | DDX | appends date | 2.4 | D |
| 20 | 102 | 1024 | HEX toggle | @413eb0 | text ↔ hex view | 2.4 | D |
| 21 | 102 | 1025 | Clear | @417d70 | clear content | 2.4 | D |
| 22 | 102 | 1081 | AutoSend | @413e40 | thread resend every cycle | 2.4 | D |
| 23 | 102 | 1082 | Cycle (ms) | — | 1–65535, default 500 | 2.4 | D |
| 24 | 102 | 1084 | CutPaper (AutoSend) | @413e80 | payload `1D 56 01 0A 0A` | 2.4 | D |
| 25 | 102 | 1226 | Content tabs 1/2/3 | @414eb0,@414f40 | 3 buffers | 2.4 | D |
| 26 | 102 | 1019 | Content edit, drag-drop file | @410d50 | file text → content | 2.4 | D |
| 27 | 102 | 1027 | Cut Paper | @413de0 | `1D 56 42 00 0A 0A 00` | 2.2 | E |
| 28 | 102 | 1026 | Open cash drawer | @413bd0 | `1B 70 00 1E FF 00` | 2.2 | E |
| 29 | 102 | 1028 | Traditional sample | @413870 | Traditional_xx.jsp + cut | 2.2, 5 | D |
| 30 | 102 | 1083 | Driver Print | @413ad0 | opens 180 | 3.16 | D |
| 31 | 102 | 1086 | Print self test page | @413a50 | `1F 1B 1F 67 00` | 2.2 | E |
| 32 | 102 | 1087 | Restore factory | @413a90 | `1F 1B 1F 11 11 00` | 2.2 | E |
| 33 | 102 | 1030 | Advanced | @413c60 | opens 140 | 3.1 | D |
| 34 | 102 | 1069 | English / 中文 | @413a30 | toggle language | 2.0 | D |
| 35 | 102 | 1152 | Clock | timer 2 | `%Y-%m-%d %H:%M:%S` | 2 | D |
| 36 | 102 | 1105 | Status line | — | messages | 2 | D |
| 37 | menu | 32794 | File > New | @417380 | clear content | 2.0 | D |
| 38 | menu | 32801 | File > Open… | @4173a0 | load .txt | 2.0 | D |
| 39 | menu | 32849 | File > Select all | @417ab0 | select all | 2.0 | D |
| 40 | menu | 32795 | File > Save | @417720 | save .txt | 2.0 | D |
| 41 | menu | 32796 | File > Save As… | @417910 | save .txt as | 2.0 | D |
| 42 | menu | 32804 | File > Close | @4172a0 | close file | 2.0 | D |
| 43 | menu | 32802 | File > Print… | @414670 | = Print 1031 | 2.0 | D |
| 44 | menu | 32799 | File > Exit | @414ce0 | quit | 2.0 | D |
| 45 | menu | 32835 | Advanced > Com Settings | @414c50 | opens 132 | 3.15 | D |
| 46 | menu | 32841 | Advanced > BlackMark | @413800 | opens 181 | 3.2 | D |
| 47 | menu | 32844,32845 | Advanced > Net Settings | @406fb0 | opens 186 | 3.9 | D |
| 48 | menu | 32800 | Logo > Logo Down | @417310 | opens 141 | 3.3 | D |
| 49 | menu | 32839,32840 | Language > English / 中文 | @414ba0,@414b80 | set language | 2.0 | D |
| 50 | menu | 32785 | Help > Printer Help | none | disabled (no handler) | 2.0 | D |
| 51 | menu | 32838 | Help > About Printer | @414bc0 | opens 100 | 3.17 | D |
| 52 | 140 | 1014 | Set Delta (combo 1007) | @407dc0 | `02 04 80 i 00` | 3.1 | E |
| 53 | 140 | 1015 | Print H | @4079b0 | `02 03 80 00` | 3.1 | E |
| 54 | 140 | 1016 | P76 density "Set" (combo 1008) | @407410 | `1F1B1F60 04 05 06 33/55/77 0A 00` | 3.1 | E |
| 55 | 140 | 1025 | Set Buzzer (combo 1012) | @407c00 | `1F1B1F42 65 65 70 08/06 0A 00` | 3.1 | E |
| 56 | 140 | 1017 | SetCodePage (combo 1023) | @407a90 | `1F1B1FFF n 0A 00` | 3.1 | E |
| 57 | 140 | 1018 | PrintCodePage | @4078b0 | code page table | 3.1 | E |
| 58 | 140 | 1067 | Print BarCode (1010 type, 1011 height) | @4075b0 | GS k test | 3.1 | E |
| 59 | 140 | 1027,1024 | Set Sensitivity (+SensH) | @4079d0 | `1F1B1F83 04 05 06 30/31 n` | 3.1 | E |
| 60 | 140 | 1035 | Set BaudRate (combo 1020) | @407120 | `1F1B1FBE i 0A 00` | 3.1 | E |
| 61 | 140 | 1033 | USB Printing | @4070a0 | `1F1B1FB8 13 14 00 00` | 3.1 | E |
| 62 | 140 | 1034 | Virtual COM | @4070e0 | `1F1B1FB8 13 14 01 00` | 3.1 | E |
| 63 | 140 | 1052 | Fix USB | @4073d0 | `1F1B1FFB 01 02 01` | 3.1 | E |
| 64 | 140 | 1053 | Random USB | @407490 | `1F1B1FFB 01 02 00` | 3.1 | E |
| 65 | 140 | 1039 | Cut With Beep Set (combo 1021) | @406d00 | `1F1B1FE0 13 14 b 04 02 03` | 3.1 | E |
| 66 | 140 | 1042 | Set Width (combo 1043) | @406980 | `1F1B1FE1 13 14 v` | 3.1 | E |
| 67 | 140 | 1044 | Close-lid cut "Set" (combo 1045) | @406a30 | `1F1B1FFC 01 02 i` | 3.1 | E |
| 68 | 140 | 1046 | Set Density (combo 1047) | @406a90 | `1F1B1F13 14 n` | 3.1 | E |
| 69 | 140 | 1048 | Alarm "Set" (1049, 1050, 1051) | @406af0 | `1F1B1FA0 mode tH tL aH aL` | 3.1 | E |
| 70 | 140 | 1054 | Language Set (combo 1055) | @406bb0 | `1F1B1F46 4F 4E 54 i` | 3.1 | E |
| 71 | 140 | 1056 | Replay Set (combo 1057) | @406c10 | `1F1B1FF4 11 22 33 55/33` | 3.1 | E |
| 72 | 140 | 1040 | InputBox Codepage "SET" (combo 1022) | @407c70 | sets text code page, saves INI | 3.1 | D |
| 73 | 140 | 1037 | Open File send | @407200 | raw file → port | 3.1 | D |
| 74 | 140 | 1036 | Set 80 BlackMark | @407190 | opens 181 | 3.2 | D |
| 75 | 140 | 1038 | Set 76 BlackMark | @407360 | opens 181, 76 flag | 3.2 | D |
| 76 | 140 | 1058 | Queuing Set | @406c80 | opens 210 | 3.14 | D |
| 77 | 140 | 1041 | Set Paper saving | @406e60 | opens 208 | 3.13 | D |
| 78 | 140 | 1083 | NV Download (1c 70) | @417310 | opens 141 | 3.3 | D |
| 79 | 140 | 1084 | NV Download (1d 28) | @406df0 | opens 197 | 3.4 | D |
| 80 | 140 | 1085 | (hidden) 图片打印(1B 2A) | @406d80 | opens 205 | 3.6 | D |
| 81 | 140 | 1026 | Print 2D Barcode | @4074d0 | opens 182 | 3.7 | D |
| 82 | 140 | 1028 | Set P76 DIP | @407540 | opens 185 | 3.8 | D |
| 83 | 140 | 1029 | Set P58 DIP | @406ed0 | opens 188 | 3.8 | D |
| 84 | 140 | 1030 | Set P80 DIP | @406f40 | opens 189 | 3.8 | D |
| 85 | 140 | 1031 | Set Net | @406fb0 | opens 186 | 3.9 | D |
| 86 | 140 | 1032 | Set Bluetooth | @407030 | opens 187 | 3.10 | D |
| 87 | 181 | 1023 | Black mark ON | @404a20 | `1F1B1F80 04 05 06 44` | 3.2 | E |
| 88 | 181 | 1014 | Black mark OFF | @404970 | `1F1B1F80 04 05 06 66 00` | 3.2 | E |
| 89 | 181 | 1067 | Max length (edit 1158) | @404de0 | `1F1B1F81 04 05 06 lo hi 00` | 3.2 | E |
| 90 | 181 | 1025 | Max width (edit 1019) | @404ed0 | `1F1B1F82 04 05 06 lo hi 00` | 3.2 | E |
| 91 | 181 | 1015 | Cut offset (edit 1082) | @404fd0 | `1D 28 46 04 00 02 dir nL nH 00` | 3.2 | E |
| 92 | 181 | 1018 | Print-start offset (edit 1157) | @404c40 | `1D 28 46 04 00 01 dir nL nH 00` | 3.2 | E |
| 93 | 181 | 1017 | Feed to next print (test) | @404b90 | `1D 0C` + 2 GBK lines | 3.2 | E |
| 94 | 181 | 1016 | Feed to next cut (test) | @404ad0 | 2 GBK lines + `0A 1D 56 01` | 3.2 | E |
| 95 | 181 | 1083 | Print one ticket (test) | @404d10 | `1D 0C` + 2 lines + `1D 56 30` | 3.2 | E |
| 96 | 181 | 1000,1001 | Offset direction (feed/back) | DDX | dir byte 0/1 | 3.2 | D |
| 97 | 141 | 1014 | Open bitmap | @416090 | load BMP, show size | 3.3 | D |
| 98 | 141 | 1015 | Download bitmap (FS q) | @416c50 | `1C 71 01 …` | 3.3 | D |
| 99 | 141 | 1016 | Print bitmap (FS p) | @416ca0 | `… 1C 70 01 3m …` | 3.3 | E |
| 100 | 141 | 1017 | Clear bitmap | @416ba0 | blank 8×8 FS q | 3.3 | E |
| 101 | 141 | 1004,1005,1006,1039 | Mode radios | DDX | m = 0..3 | 3.3 | D |
| 102 | 141 | 1024 | Cut after print | @4161d0 | appends cut | 3.3 | D |
| 103 | 141 | 1020 | Multi-logo download | @4161e0 | opens 203 | 3.5 | D |
| 104 | 141 | 1247,1000 | (hidden) Save bitmap data / Bin | no-op | none | 3.3 | D |
| 105 | 197 | 1014 | Open bitmap | @40f5f0 | load BMP | 3.4 | D |
| 106 | 197 | 1015 | Download (GS 8 L) | @40f790 | `1D 38 4C …` | 3.4 | D |
| 107 | 197 | 1016 | Print (GS ( L fn 69) | @40f840 | `… 1D 28 4C 06 00 30 45 kc1 kc2 x y …` | 3.4 | D |
| 108 | 197 | 1017 | Clear one | @40fa00 | `1D 28 4C 04 00 30 42 kc1 kc2` | 3.4 | D |
| 109 | 197 | 1227 | Clear all | @40f550 | `1D 28 4C 05 00 30 41 43 4C 52` | 3.4 | D |
| 110 | 197 | 1217,1218 | kc1 / kc2 | DDX | key codes (kc1 32..126) | 3.4 | D |
| 111 | 197 | 1004,1005,1006,1039 | Mode radios | DDX | scale x,y | 3.4 | D |
| 112 | 197 | 1024 | Cut after print | DDX | appends cut | 3.4 | D |
| 113 | 197 | 32846,32847 | (hidden) horizontal / vertical scan | none | no effect | 3.4 | D |
| 114 | 203 | 1230,1232,1235,1238,1241,1244 | Browse bmp 1..6 | @40e2e0..@40e560 | path into edit | 3.5 | D |
| 115 | 203 | 1246,1015 | Download (multi FS q); id 1015 is also mapped but has no control | @40e270 | `1C 71 n` + images | 3.5 | D |
| 116 | 205 | 1259 | Open bitmap | @40b9b0 | load BMP | 3.6 | D |
| 117 | 205 | 1261 | Print bitmap (GS v 0) | @40bb50 | `1D 76 30 00 …` | 3.6 | D |
| 118 | 205 | 1263 | Print width combo | — | 384/512/576/640 minimum width | 3.6 | D |
| 119 | 182 | 1015 | Send QR (GS ( k) | @403a10 | 4 commands | 3.7 | D |
| 120 | 182 | 1017 | Generate preview | @403c60 | EnCodeQr.dll → TempQr.bmp | 3.7 | D |
| 121 | 182 | 1016 | Clear text | @4039f0 | empties 1020 | 3.7 | D |
| 122 | 182 | 1014 | Back | @4039e0 | close | 3.7 | D |
| 123 | 182 | 1024 | Cut | @403c40 | cut variant of print | 3.7 | D |
| 124 | 182 | 1007,1008 | ECC / Scale combos | DDX | e, s bytes | 3.7 | D |
| 125 | 185 | 1014 | P76E DIP Set (+radios 1000–1047) | @40a190 | `1F1B1FBF sw 00` | 3.8 | D |
| 126 | 188 | 1014 | P58 DIP Set (+radios 1000–1006, 1039–1041) | @41ade0 | `1F1B1FBF sw 00` | 3.8 | D |
| 127 | 189 | 1014 | P80 DIP Set (+radios 1000–1006, 1039–1043, baud 1020) | @41b2e0 | `1F1B1FBF sw 00` | 3.8 | D |
| 128 | 186 | 1190 | Set IP | @419df0 | `1F1B1F22 ip4` | 3.9 | D |
| 129 | 186 | 1191 | Set mask | @419e90 | `1F1B1FB0 m4` | 3.9 | D |
| 130 | 186 | 1192 | Set gateway | @419c20 | `1F1B1FB1 g4` | 3.9 | D |
| 131 | 186 | 1193 | Set all three | @419cc0 | `1F1B1FB2 ip4 m4 g4` | 3.9 | D |
| 132 | 186 | 1022 | WiFi set | @41a0e0 | `1F1B1FB3 kt ssid 00 key 00` | 3.9 | D |
| 133 | 186 | 1196 | Set all | @419930 | `1F1B1FB4 ip4 m4 g4 kt ssid 00 key 00` | 3.9 | D |
| 134 | 186 | 1023 | CMD Set | @419f30 | `1F1B1F00 00 01 AA "cmd"` | 3.9 | D |
| 135 | 186 | 1197 | Back | @419920 | close | 3.9 | D |
| 136 | 187 | 1212 | Bluetooth Set (+1024,1025,1026) | @405420 | `1F1B1F62 74 73 0D 0A AT+NAME…` | 3.10 | D |
| 137 | 191 | 1014 | Start monitoring | @418b00 | `1B 76 00` poll on :4000 | 3.11 | D |
| 138 | 191 | 1015 | Stop monitoring | @418b90 | LEDs black | 3.11 | D |
| 139 | 191 | 1016 | Back | @419220 | stop + close | 3.11 | D |
| 140 | 204 | 1248 | Search | @40c980 | UDP `XP0001FIND` | 3.12 | D |
| 141 | 204 | 1249 | Device list (double-click) | @40ca70 | fill fields | 3.12 | D |
| 142 | 204 | 1250 | Save | @40c960 | UDP `XP0001SAVE …` | 3.12 | D |
| 143 | 204 | 1256 | DHCP checkbox | @40c9c0 | disables IP fields | 3.12 | D |
| 144 | 204 | 1251 | (hidden) Test Print | @40c970 | TCP 9100 text | 3.12 | D |
| 145 | 208 | 1270 | Top blank removal apply (1264/1265) | @410090 | `1F1B1F00 0A 00 v` | 3.13 | D |
| 146 | 208 | 1271 | Middle blank compression apply (1002–1005) | @410010 | `1F1B1F00 0A 01 v` | 3.13 | D |
| 147 | 208 | 1272 | Line-space compression apply (1006–1009) | @410050 | `1F1B1F00 0A 02 v` | 3.13 | D |
| 148 | 208 | 1273 | Barcode-height compression apply (1010–1013) | @40ffd0 | `1F1B1F00 0A 03 v` | 3.13 | D |
| 149 | 210 | 1212 | Queuing Set | @415860 | `1F1B1F84 …` ticket | 3.14 | D |
| 150 | 210 | 1213 | Queuing off | @415810 | `1F1B1F84 01 00 …` | 3.14 | D |
| 151 | 132 | 1 | ComSet OK | @409c00 | data bits/parity/stop/timeout/monitor IP | 3.15 | D |
| 152 | 132 | 2 | ComSet Cancel | MFC | close | 3.15 | D |
| 153 | 132 | 1024 | Monitor IP "Default" | @409b50 | use Printer IP | 3.15 | D |
| 154 | 132 | 1051 | Lock serial settings | @409ba0 | disable 1010–1012 | 3.15 | D |
| 155 | 180 | 1014 | Choose printer "…" | @4104b0 | select OS printer | 3.16 | D |
| 156 | 180 | 1015 | Printer (print dialog + test) | @410570 | GDI test page | 3.16 | D |
| 157 | 180 | 1 | Driver print test | @410740 | GDI test page | 3.16 | D |
| 158 | 100 | 1 | About OK | MFC | close | 3.17 | D |
| 159 | 186 | 1 | Enter key (IDOK, no button) | @41a300 | UpdateData, then close | 3.9 | D |

Count: **159 rows**.

**How completeness was checked:** `tools/check_checklist.py`. For every dialog template in `artifacts/res/dialogs.txt` it lists each PUSHBUTTON, DEFPUSHBUTTON, AUTOCHECKBOX and AUTORADIOBUTTON, every message-map command ID from `artifacts/msgmaps_app.txt`, and every menu ID from `artifacts/res/menus.txt`. It then asserts that each `(dialog, id)` appears in a checklist row, either as a row or as an input listed in a row. The excluded dialogs are 131, 192 (no class or handler) and 30721/30734 (MFC built-ins). Result: see the end of `artifacts/checklist_check.txt`.

## 7. Unknowns, bugs and confidence

### 7.1 Confidence legend per command
- **E** (emulated): bytes captured by running the real handler code in Unicorn (`tools/emu.py`, outputs in `artifacts/emu_*.txt`). Rows 9, 14–15, 27–28, 31–32, 52–71 and 87–95, plus NV print/clear (rows 99–100).
- **D** (decompiled): constants and layout read from Ghidra output plus radare2 disassembly. Every other row.
- **I** (inferred): P76E DIP bit 7 mapping (§3.8); recommended values for the uninitialised AutoIp bytes; the meaning of the proprietary `1F 1B 1F xx` and `02 xx 80` opcodes, which comes from captions only.

### 7.2 Unknowns (not verifiable statically)
1. **Printer-side semantics** of every proprietary command (`1F 1B 1F …`, `02 0x 80 …`). The bytes are exact, but what the firmware does is inferred from captions and the vendor manual (`artifacts/manual.txt`). Confidence in the bytes: high. Confidence in the effect: medium.
2. **GS 8 L length** (§3.4): the app sends p = k+9, while ESC/POS defines k+11. We cannot tell whether the target firmware expects the app's value.
3. **AutoIp Save bytes 16–17** are uninitialised stack data in the original. The reply format suggests a 2-byte field there, meaning unknown. Offsets 17–18 of the FOUND reply are also unknown.
4. **EnCodeQr.dll** is not shipped, so its exact bitmap output cannot be checked. The app formats the DLL's return value with `"%s"` and treats "(null)" (or anything that sorts at or below it) as failure: "can't create bitmap". Only the preview depends on it; the printed QR uses the printer's native commands.
5. **COM DCB zeroing** (§1.2): on real Windows, `SetCommState` with DCBlength 0 may fail. Whether COM printing ever worked is unknown. The rebuild should configure the port correctly.
6. **NetMonitor reply format**: the app sends `1B 76 00` and treats the first 4 reply bytes as ASB. The firmware's reply to that command on port 4000 is unknown.
7. **USB hotplug** behaviour on macOS has to be redesigned (IOKit notifications). Only the Windows behaviour is documented.
8. **Dialog 131** (NIC IP, `IDD_…` with IP fields) and **dialog 192** (Print Settings) have no class or handler that creates them. They are treated as dead resources.
9. **Context menu 138** (Undo/Cut/Copy/Paste/Delete/Select all) has no application handler; standard edit behaviour is assumed.
10. **New ID on non-NET ports** aborts the original app (`__report_rangecheckfailure`). The bytes it would have sent are documented but were never actually sent.
11. EN captions for Advanced come from the language function @4062a0. Buttons 1016, 1044 and 1048 are captioned just "Set", and 1040 "SET". Their meaning comes from the adjacent group labels ("Take paper timeout(s):", "Alarm timeout(s):", …).
12. **P76 black-mark math** (§3.2): the formula is from the disassembly (divsd by the double at 0x580118, which is 0.176, then truncation). The 76BM emulation lines in `emu_blackmark.txt` confirm it (cut offset 20 → `8E 00`, print start 20 → `E3 00`, cut offset 60 / MAX 300 → `53 06`); an earlier draft said 0.177.

### 7.3 Original bugs (do not reproduce)
1. DCB zeroed before SetCommState.
2. COM/LPT INI default names swapped.
3. UTF-16 timestamp appended to byte stream.
4. GS 8 L buffer overflow when h is a multiple of 8.
5. Print-start high-byte carry from cut offset (black mark).
6. Barcode height off by one.
7. AutoIp uninitialised bytes.
8. New ID abort on non-NET.
9. Driver test `EndDoc`/`DeleteDC` inside the copies loop.
10. Anti-tamper window-title check.
11. Hidden controls with no handler.
