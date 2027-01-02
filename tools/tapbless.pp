program tapbless;

{ The images that the visual tests (TapVisual) left to be looked at }

{$mode objfpc}{$H+}

uses
  Classes, SysUtils, TapVisual;

procedure usage;
begin
  writeln('usage: tapbless [options] command');
  writeln;
  writeln('  list                   the images that differ, or are new');
  writeln('  report                 a page with each of them: blessed, now, and what differs');
  writeln('  accept name ...        they are right: these are the blessed ones now');
  writeln('  accept --all');
  writeln('  reject name ...        they are wrong: forget them');
  writeln('  reject --all');
  writeln;
  writeln('  --blessed=folder       where the blessed images are (', blessed_dir, ')');
  writeln('  --output=folder        where the tests leave the others (', output_dir, ')');
end;

var
  names: TStringList;
  command, s: string;
  i, wrong: longint;
  all: boolean = false;

begin
  command := '';
  wrong := 0;
  names := TStringList.Create;
  for i := 1 to ParamCount do
  begin
    s := ParamStr(i);
    if Pos('--blessed=', s) = 1 then blessed_dir := Copy(s, 11, MaxInt)
    else if Pos('--output=', s) = 1 then output_dir := Copy(s, 10, MaxInt)
    else if s = '--all' then all := true
    else if command = '' then command := s
    else names.Add(s);
  end;

  if all then
  begin
    names.Free;
    names := pending_images;
  end;

  case command of
    'list':
      begin
        names.Free;
        names := pending_images;
        for s in names do writeln(s);
      end;
    'report':
      writeln(report_images);
    'accept', 'reject':
      begin
        if (names.Count = 0) and not all then
        begin
          usage;
          wrong := 2;
        end;
        for s in names do
          if command = 'reject' then
          begin
            reject_image(s);
            writeln('rejected ', s);
          end
          else if bless_image(s) then writeln('blessed ', s)
          else
          begin
            writeln(StdErr, 'there is no image to bless with the name ', s);
            wrong := 1;
          end;
      end;
  else
    usage;
    wrong := 2;
  end;
  names.Free;
  halt(wrong);
end.
