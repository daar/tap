unit TapVisual;

{ Visual tests: an image is compared, pixel by pixel, with the one that was
  blessed: looked at once by a person, and kept in version control.

    assert_image('menu/file', 'shot.png');

  compares shot.png with <blessed_dir>/menu/file.png. When they differ, or when
  there is no blessed one yet, the test fails and leaves in <output_dir>:

    menu/file.new.png     what it looks like now
    menu/file.diff.png    the blessed one in grey, with what differs in red

  Look at them (tapbless report makes a page of it), and bless what is right:

    tapbless accept menu/file         or: tapbless accept --all
    ./tests --bless                   run again, and bless all that differs
    TAPLIB_BLESS=menu/file ./tests    the same, for some (separated by commas)

  On a build server (CI is set) nothing is blessed: there it has to fail. }

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, FPImage;

type
  TImageStatus = (isSame, isDifferent, isOtherSize, isNotBlessed, isUnreadable);

  TImageResult = record
    status: TImageStatus;
    message: string;                        // what there is to say about it
    different, total: longint;              // pixels
    left, top, right, bottom: longint;      // the box around what differs
  end;

  TIgnoreRect = record
    x, y, w, h: longint;
  end;
  TIgnoreRects = array of TIgnoreRect;

var
  blessed_dir: string = 'tests/blessed';
  output_dir: string = 'tests/output';

  // How much a channel (0..255) can differ before the pixel does, and how
  // many pixels can differ. Zero is best, and possible when the same
  // renderer is used everywhere.
  color_tolerance: longint = 0;
  pixel_tolerance: longint = 0;

{ The image in a png file, or one in memory, against the blessed one }
procedure assert_image(const ATestName, AGotFile: string);
procedure assert_image(const ATestName: string; AGot: TFPCustomImage);

{ What is never the same (a date, a version): for the next assert_image only }
procedure ignore_rect(X, Y, W, H: longint);

{ For a test program: --bless was given }
procedure bless_all;

{ The parts of it, for tools and for tests }
function compare_images(const ABlessedFile, AGotFile, ADiffFile: string;
  const AIgnore: TIgnoreRects): TImageResult;
function valid_image_name(const AName: string): boolean;
function bless_image(const AName: string): boolean;    // what is in output_dir becomes the blessed one
procedure reject_image(const AName: string);           // it was wrong: forget it
function pending_images: TStringList;                  // names, sorted. The caller frees it
function report_images: string;                        // writes the page, and gives its name

implementation

uses
  FPReadPNG, FPWritePNG, TapLib;

var
  ignored: TIgnoreRects;
  force_bless: boolean = false;

function blessed_file(const AName: string): string;
begin
  Result := IncludeTrailingPathDelimiter(blessed_dir) + AName + '.png';
end;

function new_file(const AName: string): string;
begin
  Result := IncludeTrailingPathDelimiter(output_dir) + AName + '.new.png';
end;

function diff_file(const AName: string): string;
begin
  Result := IncludeTrailingPathDelimiter(output_dir) + AName + '.diff.png';
end;

{ A name is a path under blessed_dir, and has to stay there }
function valid_image_name(const AName: string): boolean;
var
  i: longint;
begin
  Result := false;
  if (AName = '') or (AName[1] in ['/', '.']) or (AName[Length(AName)] = '/') then exit;
  for i := 1 to Length(AName) do
    if not (AName[i] in ['a'..'z', 'A'..'Z', '0'..'9', '_', '-', '.', '/']) then exit;
  Result := (Pos('..', AName) = 0) and (Pos('//', AName) = 0);
end;

{----------------------------- Files -----------------------------}

function read_bytes(const AFile: string): TBytes;
var
  f: TFileStream;
begin
  f := TFileStream.Create(AFile, fmOpenRead or fmShareDenyNone);
  try
    Result := nil;
    SetLength(Result, f.Size);
    if f.Size > 0 then f.ReadBuffer(Result[0], f.Size);
  finally
    f.Free;
  end;
end;

{ Written next to its name first: a run that is stopped leaves no half image }
procedure copy_file(const AFrom, ATo: string);
var
  f: TFileStream;
  data: TBytes;
begin
  data := read_bytes(AFrom);
  ForceDirectories(ExtractFileDir(ExpandFileName(ATo)));
  f := TFileStream.Create(ATo + '.tmp', fmCreate);
  try
    if Length(data) > 0 then f.WriteBuffer(data[0], Length(data));
  finally
    f.Free;
  end;
  if FileExists(ATo) then DeleteFile(ATo);
  if not RenameFile(ATo + '.tmp', ATo) then
    raise Exception.Create('can not write ' + ATo);
end;

procedure save_png(AImage: TFPCustomImage; const AFile: string);
var
  writer: TFPWriterPNG;
begin
  ForceDirectories(ExtractFileDir(ExpandFileName(AFile)));
  writer := TFPWriterPNG.Create;
  try
    writer.UseAlpha := true;
    AImage.SaveToFile(AFile, writer);
  finally
    writer.Free;
  end;
end;

function load_png(const AFile: string): TFPCompactImgRGBA8Bit;
var
  reader: TFPReaderPNG;
begin
  Result := TFPCompactImgRGBA8Bit.Create(0, 0);
  reader := TFPReaderPNG.Create;
  try
    try
      Result.LoadFromFile(AFile, reader);
    except
      Result.Free;
      raise;
    end;
  finally
    reader.Free;
  end;
end;

{----------------------------- Comparing -----------------------------}

function differs(const A, B: TFPColor): boolean;

  function far(x, y: word): boolean;
  begin
    Result := Abs(longint(x shr 8) - longint(y shr 8)) > color_tolerance;
  end;

begin
  Result := far(A.Red, B.Red) or far(A.Green, B.Green) or far(A.Blue, B.Blue) or far(A.Alpha, B.Alpha);
end;

function is_ignored(AX, AY: longint; const AIgnore: TIgnoreRects): boolean;
var
  i: longint;
begin
  Result := false;
  for i := 0 to High(AIgnore) do
    with AIgnore[i] do
      if (AX >= x) and (AX < x + w) and (AY >= y) and (AY < y + h) then exit(true);
end;

function compare_images(const ABlessedFile, AGotFile, ADiffFile: string;
  const AIgnore: TIgnoreRects): TImageResult;
var
  blessed, got, diff: TFPCompactImgRGBA8Bit;
  a, b: TBytes;
  x, y: longint;
  c: TFPColor;
  grey: longint;
begin
  Result := Default(TImageResult);
  if not FileExists(ABlessedFile) then
  begin
    Result.status := isNotBlessed;
    Result.message := 'not blessed yet';
    exit;
  end;

  // nearly always: the same file, and nothing has to be unpacked
  a := read_bytes(ABlessedFile);
  b := read_bytes(AGotFile);
  if (Length(a) = Length(b)) and (Length(a) > 0) and CompareMem(@a[0], @b[0], Length(a)) then
  begin
    Result.status := isSame;
    exit;
  end;

  blessed := nil;
  got := nil;
  diff := nil;
  try
    try
      blessed := load_png(ABlessedFile);
      got := load_png(AGotFile);
    except
      on E: Exception do
      begin
        Result.status := isUnreadable;
        Result.message := 'not an image that can be read: ' + E.Message;
        exit;
      end;
    end;

    if (blessed.Width <> got.Width) or (blessed.Height <> got.Height) then
    begin
      Result.status := isOtherSize;
      Result.message := Format('%dx%d, the blessed one is %dx%d', [got.Width, got.Height, blessed.Width, blessed.Height]);
      exit;
    end;

    Result.total := got.Width*got.Height;
    Result.left := got.Width;
    Result.top := got.Height;
    Result.right := -1;
    Result.bottom := -1;
    diff := TFPCompactImgRGBA8Bit.Create(got.Width, got.Height);
    for y := 0 to got.Height-1 do
      for x := 0 to got.Width-1 do
      begin
        c := blessed.Colors[x, y];
        if differs(c, got.Colors[x, y]) and not is_ignored(x, y, AIgnore) then
        begin
          inc(Result.different);
          if x < Result.left then Result.left := x;
          if x > Result.right then Result.right := x;
          if y < Result.top then Result.top := y;
          if y > Result.bottom then Result.bottom := y;
          diff.Colors[x, y] := colRed;
        end
        else
        begin
          // light grey, so that the red is seen
          grey := 40000 + ((longint(c.Red) + c.Green + c.Blue) div 3)*25000 div 65535;
          diff.Colors[x, y] := FPColor(grey, grey, grey);
        end;
      end;

    if Result.different <= pixel_tolerance then
    begin
      Result.status := isSame;
      exit;
    end;
    Result.status := isDifferent;
    Result.message := Format('%d of %d pixels differ, in %d,%d %dx%d', [Result.different, Result.total,
      Result.left, Result.top, Result.right - Result.left + 1, Result.bottom - Result.top + 1]);
    if ADiffFile <> '' then save_png(diff, ADiffFile);
  finally
    blessed.Free;
    got.Free;
    diff.Free;
  end;
end;

{----------------------------- Blessing -----------------------------}

procedure bless_all;
begin
  force_bless := true;
end;

{ TAPLIB_BLESS: 1 or all, or some names }
function wants_bless(const AName: string): boolean;
var
  s: string;
begin
  if GetEnvironmentVariable('CI') <> '' then exit(false);
  s := GetEnvironmentVariable('TAPLIB_BLESS');
  Result := force_bless or (s = '1') or (s = 'all') or (Pos(',' + AName + ',', ',' + s + ',') > 0);
end;

procedure reject_image(const AName: string);
begin
  if not valid_image_name(AName) then exit;
  if FileExists(new_file(AName)) then DeleteFile(new_file(AName));
  if FileExists(diff_file(AName)) then DeleteFile(diff_file(AName));
end;

function bless_image(const AName: string): boolean;
begin
  Result := valid_image_name(AName) and FileExists(new_file(AName));
  if not Result then exit;
  copy_file(new_file(AName), blessed_file(AName));
  reject_image(AName);
end;

function pending_images: TStringList;
var
  list: TStringList;

  procedure look(const ADir, APrefix: string);
  var
    sr: TSearchRec;
  begin
    if FindFirst(ADir + '*', faAnyFile, sr) = 0 then
      repeat
        if (sr.Name = '.') or (sr.Name = '..') then continue;
        if (sr.Attr and faDirectory) <> 0 then
          look(ADir + sr.Name + PathDelim, APrefix + sr.Name + '/')
        else if (Length(sr.Name) > 8) and (Copy(sr.Name, Length(sr.Name) - 7, 8) = '.new.png') then
          list.Add(APrefix + Copy(sr.Name, 1, Length(sr.Name) - 8));
      until FindNext(sr) <> 0;
    FindClose(sr);
  end;

begin
  list := TStringList.Create;
  look(IncludeTrailingPathDelimiter(output_dir), '');
  list.Sort;
  Result := list;
end;

function report_images: string;
var
  names, page: TStringList;
  name, rel: string;

  procedure picture(const ATitle, AFile: string);
  begin
    if not FileExists(AFile) then exit;
    rel := StringReplace(ExtractRelativePath(ExpandFileName(Result), ExpandFileName(AFile)), PathDelim, '/', [rfReplaceAll]);
    page.Add(Format('<figure><figcaption>%s</figcaption><a href="%s"><img src="%s" alt="%s"></a></figure>',
      [ATitle, rel, rel, ATitle]));
  end;

begin
  Result := IncludeTrailingPathDelimiter(output_dir) + 'index.html';
  ForceDirectories(ExtractFileDir(ExpandFileName(Result)));
  names := pending_images;
  page := TStringList.Create;
  try
    page.Add('<!DOCTYPE html><meta charset="utf-8"><title>Images to bless</title>');
    page.Add('<style>body{font:14px system-ui,sans-serif;margin:24px;background:#eee;color:#222}' +
      'section{background:#fff;border-radius:8px;padding:12px 16px;margin:0 0 16px}' +
      'h2{font-size:16px;margin:0 0 8px}div{display:flex;gap:12px}figure{margin:0;flex:1;min-width:0}' +
      'img{max-width:100%;border:1px solid #ccc}figcaption{color:#666}code{background:#eee;padding:2px 6px}</style>');
    page.Add(Format('<h1>%d to bless</h1>', [names.Count]));
    for name in names do
    begin
      page.Add('<section><h2>' + name + '</h2><div>');
      picture('blessed', blessed_file(name));
      picture('now', new_file(name));
      picture('what differs', diff_file(name));
      page.Add('</div><p>It is right: <code>tapbless accept ' + name + '</code></p></section>');
    end;
    page.SaveToFile(Result);
  finally
    names.Free;
    page.Free;
  end;
end;

{----------------------------- Assertions -----------------------------}

procedure ignore_rect(X, Y, W, H: longint);
begin
  SetLength(ignored, Length(ignored) + 1);
  ignored[High(ignored)].x := X;
  ignored[High(ignored)].y := Y;
  ignored[High(ignored)].w := W;
  ignored[High(ignored)].h := H;
end;

procedure assert_image(const ATestName, AGotFile: string);
var
  res: TImageResult;
  ignore: TIgnoreRects;
begin
  ignore := ignored;
  ignored := nil;
  if not valid_image_name(ATestName) then
  begin
    record_failure(ATestName, 'image', 'a name of letters, digits, _ - . and /', '"' + ATestName + '"');
    exit;
  end;
  if not FileExists(AGotFile) then
  begin
    record_failure(ATestName, 'image', 'an image', 'there is no file ' + AGotFile);
    exit;
  end;

  reject_image(ATestName);      // of the run before
  res := compare_images(blessed_file(ATestName), AGotFile, diff_file(ATestName), ignore);
  if res.status = isSame then exit;

  copy_file(AGotFile, new_file(ATestName));
  if wants_bless(ATestName) then
  begin
    bless_image(ATestName);
    writeln('# blessed ', ATestName);
    exit;
  end;
  record_failure(ATestName, 'image', blessed_file(ATestName), res.message + ': see ' + new_file(ATestName) +
    ', and if it is right: tapbless accept ' + ATestName);
end;

procedure assert_image(const ATestName: string; AGot: TFPCustomImage);
var
  name: string;
begin
  name := GetTempFileName('', 'tapvisual');
  try
    save_png(AGot, name);
    assert_image(ATestName, name);
  finally
    DeleteFile(name);
  end;
end;

end.
