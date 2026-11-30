"""Run with: python3 -m unittest discover -s tests -v."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
EDITORS = [shutil.which(name) for name in ('vim', 'nvim') if shutil.which(name)]


class OpenExternalTest(unittest.TestCase):
    def test_gx_uses_explorer_path(self):
        for editor in EDITORS:
            for detail in (0, 1):
                for directory_entry in (False, True):
                    with self.subTest(editor=editor, detail=detail,
                                      directory_entry=directory_entry):
                        self.check_gx(editor, detail, directory_entry)

    def check_gx(self, editor, detail, directory_entry):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp).resolve()
            directory = tmp / 'explored directory'
            directory.mkdir()
            target = directory / "a 'quote' café #%.txt"
            if directory_entry:
                target.mkdir()
            else:
                target.touch()
            bindir = tmp / 'bin'
            bindir.mkdir()
            opener = bindir / ('open' if sys.platform == 'darwin' else 'xdg-open')
            opener.write_text('#!/bin/sh\nprintf "%s\\n" "$#" "$@" > "$CAPTURE"\n')
            opener.chmod(0o755)
            script = tmp / 'test.vim'
            script.write_text(
                'set nocompatible\n'
                f'set rtp^={ROOT}\n'
                'set encoding=utf-8 shell=/bin/sh\n'
                'runtime plugin/vimexplorer.vim\n'
                # A global handler must not override the explorer's handler.
                'nnoremap gx :let g:wrong_handler = 1<CR>\n'
                f'let g:vimexplorer_detail = {detail}\n'
                'call vimexplorer#Open($TEST_DIR)\n'
                'call cursor(1, 1)\n'
                'normal gx\n'
                'qa!\n')
            capture = tmp / 'capture'
            env = dict(os.environ, PATH=str(bindir), TEST_DIR=str(directory),
                       CAPTURE=str(capture))
            result = subprocess.run(
                [editor, '-u', 'NONE', '-i', 'NONE', '-n', '-es', '-S', str(script)],
                cwd=tmp, env=env, capture_output=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr.decode())
            self.assertTrue(capture.exists(), 'gx did not invoke the native opener')
            self.assertEqual(capture.read_text().splitlines(), ['1', str(target)])
