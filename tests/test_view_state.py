"""Check that view preferences survive separate editor processes."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
EDITORS = [editor for name in ('vim', 'nvim') if (editor := shutil.which(name))]
SETUP = r"""
set nocompatible
execute 'set runtimepath^=' . fnameescape($PLUGIN)
let g:vimexplorer_show_hidden = 1
let g:vimexplorer_detail = 0
runtime plugin/vimexplorer.vim
call vimexplorer#Open($DIRECTORY)
"""

REPORT = r"""
let entries = join(getline(1, '$'), "\n")
let hidden = entries =~# '\.hidden'
let detail = entries =~# '\v/\d+ [-dl][rwx-]{9}'
call writefile([printf('%d %d', hidden, detail)], $RESULT)
qa!
"""


class ViewStateTests(unittest.TestCase):
    def test_toggle_settings_survive_restarts(self):
        for editor in EDITORS:
            with self.subTest(editor=editor), tempfile.TemporaryDirectory() as folder:
                temp = Path(folder)
                listing = temp / 'listing'
                listing.mkdir()
                (listing / '.hidden').touch()
                (listing / 'visible').touch()
                result = temp / 'result'
                script = temp / 'check.vim'
                state = temp / 'state'
                env = dict(os.environ, PLUGIN=str(ROOT), DIRECTORY=str(listing), RESULT=str(result),
                           XDG_STATE_HOME=str(state), NVIM_LOG_FILE=str(temp / 'nvim.log'))

                def check(keys, expected):
                    script.write_text(SETUP + keys + REPORT)
                    proc = subprocess.run(
                        [editor, '-Nu', 'NONE', '-n', '-i', 'NONE', '-es',
                         '-V1' + str(temp / 'vim.log'), '-S', str(script)],
                        env=env, cwd=temp, text=True, capture_output=True, timeout=5)
                    self.assertEqual(proc.returncode, 0, proc.stderr)
                    self.assertEqual(result.read_text().strip(), expected)

                check('', '1 0')
                self.assertFalse((state / 'vimexplorer').exists(), 'reading defaults created state')
                check('normal gh\nnormal gd\n', '0 1')
                check('', '0 1')
                check('normal gh\n', '1 1')
                check('', '1 1')

                # Invalid state falls back to the configured preference without
                # overwriting the other saved setting.
                (state / 'vimexplorer' / 'show-hidden').write_text('invalid\n')
                check('', '1 1')
