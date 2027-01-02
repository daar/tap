program selftest;

{ The tests of TapLib, with TapLib. What has to fail runs in this same program,
  started again with a name as its parameter: the output of that is looked at. }

{$mode objfpc}{$H+}

uses
  {$ifdef unix} cthreads, {$endif}
  Classes, SysUtils, Process, FPImage, FPWritePNG, TapLib, TestReporter, TapVisual;

var
  dir: string;

{----------------------------- What is started -----------------------------}

procedure fails_once;
begin
  assert_equal('two and two', 5, 4);
end;

procedure raises;
begin
  raise Exception.Create('oops');
end;

procedure passes;
begin
  assert_true('true', true);
end;

procedure shot;
begin
  ignore_rect(0, 0, 1, 1);
  assert_image('menu/file', dir + 'shot.png');
end;

procedure start(const AWhat: string);
begin
  dir := IncludeTrailingPathDelimiter(ParamStr(2));
  blessed_dir := dir + 'blessed';
  output_dir := dir + 'output';
  if ParamStr(3) = '--bless' then bless_all;
  case ParamStr(4) of
    'junit': set_reporter(TJUnitReporter.Create(dir + 'junit.xml'));
    'github': set_reporter(rtGitHubActions);
  end;
  start_tests;
  start_unit('inner');
  if AWhat = 'core' then
  begin
    register_test('fails', @fails_once);
    register_test('raises', @raises);
    register_test('nothing', nil);
    register_test('passes', @passes);
  end
  else register_test('shot', @shot);
  run_tests;
  end_tests;
end;

{----------------------------- Helpers -----------------------------}

function again(const AWhat: string; const AArgs: array of string; const AEnv: array of string; out ACode: longint): string;
var
  p: TProcess;
  s: string;
  i: longint;
  buf: array[0..4095] of char;
begin
  p := TProcess.Create(nil);
  try
    p.Executable := ParamStr(0);
    p.Parameters.Add(AWhat);
    p.Parameters.Add(dir);
    for s in AArgs do p.Parameters.Add(s);
    for i := 1 to GetEnvironmentVariableCount do
      if (Pos('CI=', GetEnvironmentString(i)) <> 1) and (Pos('TAPLIB_BLESS=', GetEnvironmentString(i)) <> 1) then
        p.Environment.Add(GetEnvironmentString(i));
    for s in AEnv do p.Environment.Add(s);
    p.Options := [poUsePipes, poStderrToOutPut];
    p.Execute;
    Result := '';
    repeat
      i := p.Output.Read(buf, SizeOf(buf));
      SetString(s, pchar(@buf[0]), i);
      Result := Result + s;
    until i <= 0;
    p.WaitOnExit;
    ACode := ord(p.ExitStatus <> 0);
  finally
    p.Free;
  end;
end;

procedure assert_has(const ATestName, APart, AText: string);
begin
  if Pos(APart, AText) = 0 then assert_equal(ATestName, APart, AText);
end;

procedure draw(const AFile: string; AWidth, AHeight, ASpot, ACorner: longint);
var
  img: TFPCompactImgRGBA8Bit;
  w: TFPWriterPNG;
  x, y: longint;
begin
  img := TFPCompactImgRGBA8Bit.Create(AWidth, AHeight);
  w := TFPWriterPNG.Create;
  for y := 0 to AHeight-1 do
    for x := 0 to AWidth-1 do img.Colors[x, y] := colGreen;
  for x := 3 to 3 + ASpot - 1 do img.Colors[x, 2] := FPColor($1000, $2000, $3000);
  if ACorner <> 0 then img.Colors[0, 0] := colBlue;
  ForceDirectories(ExtractFileDir(AFile));
  img.SaveToFile(AFile, w);
  w.Free;
  img.Free;
end;

{----------------------------- The tests -----------------------------}

procedure core_output;
var
  s: string;
  code: longint;
begin
  s := again('core', [], [], code);
  assert_equal('it fails', 1, code);
  assert_has('the name of the one that failed', 'assertion: two and two', s);
  assert_has('an exception is a failure', 'Exception: oops', s);
  assert_has('a test without a procedure', 'not ok 3 - inner::nothing', s);
  assert_has('the others still run', 'ok 4 - inner::passes', s);
  assert_has('all are counted', '# fail  3', s);
  s := again('core', ['-', 'github'], [], code);
  assert_has('github', '::error title=inner::fails::two and two: equal expected 5, got 4', s);
  again('core', ['-', 'junit'], [], code);
  with TStringList.Create do
  begin
    LoadFromFile(dir + 'junit.xml');
    assert_has('junit', 'two and two: equal expected 5, got 4', Text);
    Free;
  end;
end;

procedure names;
begin
  assert_true('a path', valid_image_name('menu/file-1_b.x'));
  assert_false('empty', valid_image_name(''));
  assert_false('up', valid_image_name('a/../b'));
  assert_false('from the root', valid_image_name('/a'));
  assert_false('hidden', valid_image_name('.a'));
  assert_false('a folder', valid_image_name('a/'));
  assert_false('a space', valid_image_name('a b'));
  assert_false('nothing between', valid_image_name('a//b'));
end;

procedure compare;
var
  r: TImageResult;
  rects: TIgnoreRects;
begin
  draw(dir + 'a.png', 20, 10, 0, 0);
  draw(dir + 'b.png', 20, 10, 4, 0);
  draw(dir + 'c.png', 21, 10, 0, 0);
  r := compare_images(dir + 'a.png', dir + 'a.png', '', nil);
  assert_true('the same', r.status = isSame);
  r := compare_images(dir + 'a.png', dir + 'b.png', dir + 'd.png', nil);
  assert_true('different', r.status = isDifferent);
  assert_equal('says where', '4 of 200 pixels differ, in 3,2 4x1', r.message);
  assert_true('a picture of it', FileExists(dir + 'd.png'));
  r := compare_images(dir + 'a.png', dir + 'c.png', '', nil);
  assert_true('another size', r.status = isOtherSize);
  assert_equal('says which', '21x10, the blessed one is 20x10', r.message);
  r := compare_images(dir + 'no.png', dir + 'a.png', '', nil);
  assert_true('not blessed', r.status = isNotBlessed);
  with TStringList.Create do
  begin
    Text := 'not a picture';
    SaveToFile(dir + 'bad.png');
    Free;
  end;
  r := compare_images(dir + 'a.png', dir + 'bad.png', '', nil);
  assert_true('unreadable', r.status = isUnreadable);

  SetLength(rects, 1);
  rects[0].x := 3; rects[0].y := 2; rects[0].w := 4; rects[0].h := 1;
  assert_true('ignored', compare_images(dir + 'a.png', dir + 'b.png', '', rects).status = isSame);
  rects[0].w := 3;
  assert_equal('not all of it', 1, compare_images(dir + 'a.png', dir + 'b.png', '', rects).different);
  rects[0].w := 4; rects[0].y := 3;
  assert_equal('another row', 4, compare_images(dir + 'a.png', dir + 'b.png', '', rects).different);

  pixel_tolerance := 4;
  assert_true('some may differ', compare_images(dir + 'a.png', dir + 'b.png', '', nil).status = isSame);
  pixel_tolerance := 0;
  color_tolerance := 255;
  assert_true('and how much', compare_images(dir + 'a.png', dir + 'b.png', '', nil).status = isSame);
  color_tolerance := 0;
end;

procedure blessing;
var
  s: string;
  code: longint;
  list: TStringList;
begin
  blessed_dir := dir + 'blessed';
  output_dir := dir + 'output';
  again('shot', [], [], code);
  assert_equal('no image at all', 1, code);

  draw(dir + 'shot.png', 20, 10, 0, 0);
  s := again('shot', [], [], code);
  assert_equal('a new one fails', 1, code);
  assert_has('and says what to do', 'tapbless accept menu/file', s);
  list := pending_images;
  assert_equal('it waits', 'menu/file', Trim(list.Text));
  list.Free;
  assert_false('not another', bless_image('menu/other'));
  assert_false('not outside', bless_image('../x'));
  assert_true('blessed', bless_image('menu/file'));
  again('shot', [], [], code);
  assert_equal('now it is right', 0, code);

  draw(dir + 'shot.png', 20, 10, 0, 1);
  again('shot', [], [], code);
  assert_equal('what is ignored', 0, code);

  draw(dir + 'shot.png', 20, 10, 5, 0);
  s := again('shot', [], [], code);
  assert_equal('another picture fails', 1, code);
  assert_has('how many', '5 of 200 pixels differ, in 3,2 5x1', s);
  with TStringList.Create do
  begin
    LoadFromFile(report_images);
    assert_has('the page has the blessed one', '<img src="../blessed/menu/file.png"', Text);
    assert_has('and the new one', '<img src="menu/file.new.png"', Text);
    assert_has('and what differs', '<img src="menu/file.diff.png"', Text);
    Free;
  end;

  again('shot', [], ['TAPLIB_BLESS=menu/other'], code);
  assert_equal('another is blessed', 1, code);
  again('shot', [], ['TAPLIB_BLESS=1', 'CI=true'], code);
  assert_equal('never on a build server', 1, code);
  s := again('shot', [], ['TAPLIB_BLESS=menu/other,menu/file'], code);
  assert_equal('blessed by name', 0, code);
  assert_has('and says so', '# blessed menu/file', s);
  draw(dir + 'shot.png', 30, 10, 0, 0);
  again('shot', ['--bless'], [], code);
  assert_equal('blessed by parameter', 0, code);
  s := again('shot', [], [], code);
  assert_equal('and it stays', 0, code);

  draw(dir + 'shot.png', 20, 10, 0, 0);
  again('shot', [], [], code);
  reject_image('menu/file');
  reject_image('../x');
  list := pending_images;
  assert_equal('nothing waits', 0, list.Count);
  list.Free;
end;

procedure in_memory;
var
  img: TFPMemoryImage;
  list: TStringList;
begin
  img := TFPMemoryImage.Create(4, 4);
  img.UsePalette := false;
  img.Colors[1, 1] := colWhite;
  bless_all;
  assert_image('memory', img);
  assert_true('blessed', FileExists(dir + 'blessed/memory.png') or (GetEnvironmentVariable('CI') <> ''));
  if GetEnvironmentVariable('CI') = '' then assert_image('memory', img);
  img.Free;
  list := pending_images;
  list.Free;
end;

procedure clean(const ADir: string);
var
  sr: TSearchRec;
begin
  if FindFirst(ADir + '*', faAnyFile, sr) = 0 then
    repeat
      if (sr.Name = '.') or (sr.Name = '..') then continue;
      if (sr.Attr and faDirectory) <> 0 then clean(ADir + sr.Name + PathDelim)
      else DeleteFile(ADir + sr.Name);
    until FindNext(sr) <> 0;
  FindClose(sr);
  RemoveDir(ADir);
end;

begin
  if (ParamStr(1) = 'core') or (ParamStr(1) = 'shot') then start(ParamStr(1));

  dir := GetTempFileName('', 'taplib') + PathDelim;
  DeleteFile(ExcludeTrailingPathDelimiter(dir));
  ForceDirectories(dir);
  start_tests;
  start_unit('taplib');
  register_test('what fails', @core_output);
  start_unit('tapvisual');
  register_test('names', @names);
  register_test('comparing', @compare);
  register_test('blessing', @blessing);
  if GetEnvironmentVariable('CI') = '' then register_test('an image in memory', @in_memory);
  run_tests;
  clean(dir);
  end_tests;
end.
