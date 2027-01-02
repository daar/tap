# TapLib
Test Anything Protocol


## Visual tests

`TapVisual` compares an image with one that was *blessed*: looked at once by a
person, and kept in version control. It is an exact comparison of pixels, so it
needs no service and gives the same answer every time.

```pascal
uses TapLib, TapVisual;

procedure FileMenu;
begin
  make_screenshot('shot.png');
  ignore_rect(700, 10, 80, 20);     // a clock: for the next image only
  assert_image('menu/file', 'shot.png');
end;
```

It is compared with `tests/blessed/menu/file.png`. When they differ, or when
there is no blessed one yet, the test fails and leaves the new image and a
picture of what differs in `tests/output`. Look at them, and bless what is right:

```bash
tapbless report              # a page with blessed, now, and what differs
tapbless list
tapbless accept menu/file    # or --all
tapbless reject menu/file
```

Or run the tests again with `TAPLIB_BLESS=menu/file` (or `1` for all); a test
program can call `bless_all` for a parameter of its own. When `CI` is set nothing
is blessed. Commit `tests/blessed`, and ignore `tests/output`.

`blessed_dir`, `output_dir`, `color_tolerance` (of a channel, 0 to 255) and
`pixel_tolerance` can be set. Build `tapbless` with `make`.

## Tests

`make test` runs the tests of TapLib itself.
