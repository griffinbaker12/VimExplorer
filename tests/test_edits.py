"""Filesystem regression tests. Run with python3 -m unittest discover -s tests."""
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parents[1]
EDITORS = [editor for name in ('vim', 'nvim') if (editor := shutil.which(name))]
SCRIPT = r"""
set nocompatible encoding=utf-8 shell=/bin/sh
execute 'set runtimepath^=' . fnameescape($PLUGIN)
runtime plugin/vimexplorer.vim
let g:test_default_detail = g:vimexplorer_detail
let g:vimexplorer_detail = 1

function! EntryLine(name) abort
  let pattern = '  ' . a:name
  for n in range(1, line('$'))
    if strpart(getline(n), strlen(getline(n)) - strlen(pattern)) ==# pattern
      return n
    endif
  endfor
  throw 'entry missing: ' . a:name . ' in ' . string(getline(1, '$'))
endfunction

function! RenameEntry(old, new) abort
  let n = EntryLine(a:old)
  let original = getline(n)
  call setline(n, strpart(original, 0, strlen(original) - strlen(a:old)) . a:new)
endfunction

function! Save(keys) abort
  call feedkeys(a:keys, 'nt')
  write
endfunction

function! Report(value) abort
  call writefile([string(a:value)], $RESULT, 'a')
endfunction
"""


class EditTests(unittest.TestCase):
    def exercise(self, entries, script, verify, *, quiet=False):
        for editor in EDITORS:
            with self.subTest(editor=editor), tempfile.TemporaryDirectory() as temp:
                work = Path(temp).resolve()
                listing = work / 'files'
                listing.mkdir()
                for name, contents in entries.items():
                    file = listing / name
                    file.parent.mkdir(parents=True, exist_ok=True)
                    if contents is None:
                        file.mkdir()
                    elif isinstance(contents, tuple):
                        if contents[0] == 'link':
                            file.symlink_to(contents[1])
                        else:
                            file.write_bytes(contents[1])
                            file.chmod(contents[0])
                    else:
                        file.write_text(contents)
                source = work / 'test.vim'
                source.write_text(SCRIPT + '\ntry\n' + textwrap.dedent(script) + r"""
catch
  call Report(v:exception . ' at ' . v:throwpoint)
  cquit
endtry
qa!
""")
                env = dict(os.environ, PLUGIN=str(ROOT), LISTING=str(listing),
                           RESULT=str(work / 'result'), XDG_CACHE_HOME=str(work / 'cache'),
                           XDG_STATE_HOME=str(work / 'state'), XDG_DATA_HOME=str(work / 'data'))
                result = subprocess.run(
                    [editor, '-Nu', 'NONE', '-i', 'NONE', '-n', '-es',
                     '-V1' + str(work / 'log'), '-S', str(source)],
                    cwd=work, env=env, capture_output=True, text=True, timeout=10)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                if quiet:
                    self.assertNotIn('is a directory', result.stdout + result.stderr)
                    self.assertNotIn('[New DIRECTORY]', result.stdout + result.stderr)
                    self.assertNotIn('vimexplorer://', result.stdout + result.stderr)
                observations = (work / 'result')
                verify(listing, observations.read_text().splitlines() if observations.exists() else [])

    def test_reordering_keeps_file_identity(self):
        def verify(path, _):
            self.assertEqual((path / 'new-from-a').read_text(), 'A')
            self.assertEqual((path / 'new-from-b').read_text(), 'B')
            self.assertFalse((path / 'a').exists())
            self.assertFalse((path / 'b').exists())
        self.exercise({'a': 'A', 'b': 'B'}, """
            call vimexplorer#Open($LISTING)
            call RenameEntry('a', 'new-from-a')
            call RenameEntry('b', 'new-from-b')
            1move 2
            call Save('y')
        """, verify)

    def test_delete_and_create_are_distinct(self):
        def verify(path, _):
            self.assertFalse((path / 'a').exists())
            self.assertEqual((path / 'fresh').read_bytes(), b'')
            self.assertTrue((path / 'new-dir').is_dir())
            self.assertEqual((path / 'new-dir' / 'nested').read_bytes(), b'')
        self.exercise({'a': 'old payload'}, """
            call vimexplorer#Open($LISTING)
            call deletebufline('%', EntryLine('a'))
            call append('$', ['fresh', 'new-dir/', 'new-dir/nested'])
            call Save('Y')
        """, verify)

    def test_cancel_leaves_all_operations_pending(self):
        def verify(path, output):
            self.assertEqual((path / 'a').read_text(), 'payload')
            self.assertFalse((path / 'renamed').exists())
            self.assertFalse((path / 'fresh').exists())
            self.assertEqual(output, ['1'])
        self.exercise({'a': 'payload'}, """
            call vimexplorer#Open($LISTING)
            call RenameEntry('a', 'renamed')
            call append('$', 'fresh')
            call Save('n')
            call Report(&modified)
        """, verify)

    def test_enter_and_escape_keep_edits_pending(self):
        def verify(path, output):
            self.assertFalse((path / 'fresh').exists())
            self.assertEqual(output, ['1', '1'])
        self.exercise({}, r"""
            call vimexplorer#Open($LISTING)
            call setline(1, 'fresh')
            call Save("\<CR>")
            call Report(&modified)
            call Save("\<Esc>")
            call Report(&modified)
        """, verify)

    def test_conflicts_fail_before_any_operation(self):
        def verify(path, output):
            self.assertEqual((path / 'a').read_text(), 'payload')
            self.assertFalse((path / 'renamed').exists())
            self.assertEqual((path / 'fresh').read_text(), 'external payload')
            self.assertIn('destination already exists', output[0])
            self.assertEqual(output[1], '1')
        self.exercise({'a': 'payload'}, """
            call vimexplorer#Open($LISTING)
            call RenameEntry('a', 'renamed')
            call append('$', 'fresh')
            call writefile(['external payload'], $LISTING . '/fresh', 'b')
            try
              write
            catch
              call Report(v:exception)
            endtry
            call Report(&modified)
        """, verify)

    def test_reopen_preserves_unsaved_edits(self):
        def verify(path, output):
            self.assertTrue((path / 'a').exists())
            self.assertFalse((path / 'renamed').exists())
            self.assertEqual(output, ['1', '1'])
        self.exercise({'a': 'payload'}, """
            call vimexplorer#Open($LISTING)
            call RenameEntry('a', 'renamed')
            enew
            call vimexplorer#Open($LISTING)
            call Report(&modified)
            call Report(getline(EntryLine('renamed')) =~# 'renamed$')
        """, verify)

    def test_delete_dangling_symlink(self):
        def verify(path, _):
            self.assertFalse((path / 'broken').is_symlink())
        self.exercise({'broken': ('link', 'missing')}, """
            call vimexplorer#Open($LISTING)
            call deletebufline('%', EntryLine('broken'))
            call Save('y')
        """, verify)

    def test_copy_preserves_bytes_mode_and_symlink(self):
        data = b'\0payload\xff\n'
        def verify(path, _):
            original = path / 'src' / 'run'
            copied = path / 'dest' / 'run'
            self.assertEqual(original.read_bytes(), data)
            self.assertEqual(copied.read_bytes(), data)
            self.assertEqual(stat.S_IMODE(copied.stat().st_mode), 0o755)
            self.assertEqual(os.readlink(path / 'dest' / 'link'), 'run')
        self.exercise({'src/run': (0o755, data), 'src/link': ('link', 'run'), 'dest': None}, """
            call vimexplorer#Open($LISTING . '/src')
            normal! gg2yy
            call vimexplorer#Open($LISTING . '/dest')
            normal! p
            call Save('y')
        """, verify)

    def test_cross_directory_move_updates_loaded_buffer(self):
        def verify(path, output):
            self.assertFalse((path / 'src' / 'name').exists())
            self.assertEqual((path / 'dest' / 'name').read_text(), 'original')
            self.assertEqual(output, ["'dest/name'", '1'])
        self.exercise({'src/name': 'original', 'dest': None}, """
            execute 'edit ' . fnameescape($LISTING . '/src/name')
            let file = bufnr('%')
            call setline(1, 'unsaved buffer text')
            call vimexplorer#Open($LISTING . '/src')
            normal! dd
            call vimexplorer#Open($LISTING . '/dest')
            normal! p
            call Save('y')
            call Report(strpart(fnamemodify(bufname(file), ':p'), strlen($LISTING) + 1))
            call Report(getbufvar(file, '&modified'))
        """, verify)

    def test_extensions_are_not_highlighted_as_dotfiles(self):
        self.exercise({'tools.d': None, '.config': None, 'app.py': 'data',
                       '.gitignore': 'data'}, r"""
            syntax enable
            let g:vimexplorer_show_hidden = 1
            for detail in [0, 1]
              let g:vimexplorer_detail = detail
              call vimexplorer#Open($LISTING)
              for n in range(1, line('$'))
                let dot = match(getline(n), '\.') + 1
                let groups = map(synstack(n, dot), 'synIDattr(v:val, "name")')
                call Report(index(groups, 'VimExplorerDotfile') >= 0)
              endfor
              bwipeout!
            endfor
        """, lambda _, output: self.assertEqual(output, ['1', '0', '1', '0'] * 2))

    def test_save_keeps_cursor_on_new_file_after_sorting(self):
        def verify(path, output):
            self.assertTrue((path / 'aardvark.txt').is_file())
            self.assertTrue((path / 'docs' / 'note.txt').is_file())
            self.assertEqual(output, [
                "['aardvark.txt', 1, 'a']", "['docs/', 1, 'd']",
            ])
        self.exercise({'middle.txt': 'keep', 'zulu.txt': 'keep'}, r"""
            call vimexplorer#Open($LISTING)
            normal! Goaardvark.txt
            execute "normal! \<Esc>"
            call Save('y')
            call Report([matchstr(getline('.'), 'aardvark\.txt$'), line('.'), getline('.')[col('.') - 1]])
            normal! Godocs/note.txt
            execute "normal! \<Esc>"
            call Save('y')
            call Report([matchstr(getline('.'), 'docs/$'), line('.'), getline('.')[col('.') - 1]])
        """, verify)

    def test_ids_are_concealed_on_directory_and_file_rows(self):
        self.exercise({'folder': None, '.hidden': None, 'file': 'contents'}, r"""
            syntax enable
            let g:vimexplorer_show_hidden = 1
            for detail in [0, 1]
              let g:vimexplorer_detail = detail
              call vimexplorer#Open($LISTING)
              let rows = getline(1, '$')
              call Report(len(rows))
              for n in range(1, len(rows))
                let id_length = strlen(matchstr(rows[n - 1], '^/\d\+ '))
                let columns = range(1, id_length)
                call Report(id_length > 0 && empty(filter(columns, '!synconcealed(n, v:val)[0]')))
                call Report(synconcealed(n, strlen(rows[n - 1]))[0])
              endfor
              bwipeout!
            endfor
        """, lambda _, output: self.assertEqual(output, ['3', '1', '0', '1', '0', '1', '0'] * 2))

    def test_explorer_inherits_line_number_options(self):
        self.exercise({'first': None, 'second': None}, """
            set number relativenumber
            call vimexplorer#Open($LISTING)
            call Report([&l:number, &l:relativenumber])
            set number norelativenumber
            call vimexplorer#Open($LISTING . '/first')
            call Report([&l:number, &l:relativenumber])
            set nonumber norelativenumber
            call vimexplorer#Open($LISTING . '/second')
            call Report([&l:number, &l:relativenumber])
        """, lambda _, output: self.assertEqual(output, ['[1, 1]', '[1, 0]', '[0, 0]']))

    def test_default_listing_shows_filenames_only(self):
        self.exercise({'item': 'data'}, r"""
            let g:vimexplorer_detail = g:test_default_detail
            call vimexplorer#Open($LISTING)
            call Report(line('$'))
            call Report(getline(1) =~# '^/\d\+ item$')
            call Report(stridx(vimexplorer#StatusLine(), $LISTING) >= 0)
        """, lambda _, output: self.assertEqual(output, ['1', '1', '1']))

    def test_view_settings_follow_directory_navigation(self):
        self.exercise({'child/.child-hidden': 'data', 'child/visible': 'data',
                       '.parent-hidden': 'data', 'parent-visible': 'data',
                       'sibling/.sibling-hidden': 'data'}, r"""
            let g:vimexplorer_show_hidden = 0
            let g:vimexplorer_detail = 0
            call vimexplorer#Open($LISTING)
            call vimexplorer#Open($LISTING . '/child')
            normal gh
            normal gd
            call Report(join(getline(1, '$')) =~# '\.child-hidden')
            normal -
            call Report(join(getline(1, '$')) =~# '\.parent-hidden')
            call Report(getline(1) =~# '^/\d\+ [-dl][rwx-]\{9}')
            call vimexplorer#Open($LISTING . '/sibling')
            call Report(join(getline(1, '$')) =~# '\.sibling-hidden')
            normal gh
            normal gd
            normal -
            call Report(join(getline(1, '$')) !~# '\.parent-hidden')
            call Report(getline(1) !~# '^/\d\+ [-dl][rwx-]\{9}')
        """, lambda _, output: self.assertEqual(output, ['1'] * 6))

    def test_view_toggle_preserves_pending_edits_in_other_directories(self):
        def verify(path, output):
            self.assertEqual(output, ['1', '1', '1'])
            self.assertTrue((path / 'child' / 'pending').is_file())
        self.exercise({'child/item': 'data', '.hidden': 'data'}, r"""
            call vimexplorer#Open($LISTING . '/child')
            call RenameEntry('item', 'pending')
            normal -
            normal gh
            normal gd
            call vimexplorer#Open($LISTING . '/child')
            call Report(&modified)
            call Report(join(getline(1, '$')) =~# 'pending')
            call Save('y')
            call Report(getline(1) =~# '^/\d\+ pending$')
        """, verify)

    def test_directory_navigation_shows_path_once(self):
        self.exercise({'child/file': 'data'}, r"""
            messages clear
            let shortmess_before = &shortmess
            execute 'cd ' . fnameescape($LISTING)
            edit .
            call Report(vimexplorer#StatusLine() ==# $LISTING)
            edit child
            call Report(vimexplorer#StatusLine() ==# $LISTING . '/child')
            normal -
            call Report(vimexplorer#StatusLine() ==# $LISTING)
            execute 'edit ' . fnameescape($LISTING . '/child/file')
            call Report(&buftype ==# '' && getline(1) ==# 'data')
            edit .
            call Report(vimexplorer#StatusLine() ==# $LISTING)
            sleep 20m
            call Report(&shortmess ==# shortmess_before)
            let history = execute('messages')
            call Report(history !~# 'vimexplorer://\|\[New DIRECTORY\]\|is a directory')
        """, lambda _, output: self.assertEqual(output, ['1'] * 7), quiet=True)

    def test_queued_directory_replaced_by_file_uses_normal_read(self):
        self.exercise({'target': None}, r"""
            let path = $LISTING . '/target'
            execute 'badd ' . fnameescape(path)
            call delete(path, 'd')
            call writefile(['replacement'], path)
            execute 'edit ' . fnameescape(path)
            call Report(&buftype ==# '' && getline(1) ==# 'replacement')
        """, lambda _, output: self.assertEqual(output, ['1']))

    def test_window_bar_follows_the_working_directory(self):
        self.exercise({'src/two.words & work/file': 'data'}, r"""
            function! CurrentBar() abort
              if exists('+winbar')
                return empty(&l:winbar) ? '' : trim(substitute(eval(strpart(&l:winbar, 2)), '^%#StatusLine#', '', ''))
              endif
              return trim(join(get(menu_info('WinBar'), 'submenus', [])))
            endfunction
            let mapleader = ','
            execute 'cd ' . fnameescape($LISTING)
            call vimexplorer#Open($LISTING)
            call Report(CurrentBar())
            call vimexplorer#Open($LISTING . '/src')
            call Report(CurrentBar())
            vsplit
            call vimexplorer#Open($LISTING . '/src/two.words & work')
            call Report(CurrentBar())
            normal ,cd
            call Report(getcwd() ==# $LISTING . '/src/two.words & work')
            call Report(CurrentBar())
            wincmd p
            call Report(CurrentBar() ==# $LISTING . '/src/')
            execute 'cd ' . fnameescape($LISTING)
            call Report(CurrentBar())
            wincmd p
            call Report(CurrentBar())
            execute 'edit ' . fnameescape($LISTING . '/src/two.words & work/file')
            call Report(CurrentBar())
        """, lambda _, output: self.assertEqual(output, [
            "''", "'src/'", "'src/two.words & work/'", '1', "''", '1',
            "'src/'", "'src/two.words & work/'", "''",
        ]))

    def test_directory_navigation_uses_default_bindings(self):
        self.exercise({'folder/file.txt': 'file'}, r"""
            execute 'edit ' . fnameescape($LISTING)
            call Report(&filetype)
            call cursor(EntryLine('folder/'), 1)
            execute "normal \<CR>"
            call Report(EntryLine('file.txt'))
            normal -
            call Report(EntryLine('folder/'))
        """, lambda _, output: self.assertEqual(output, ["'vimexplorer'", '1', '1']))
