" plugin/vimexplorer.vim
" VimExplorer - An oil.nvim-style file explorer for Vim

" Prevent loading twice
if exists('g:loaded_vimexplorer')
  finish
endif
let g:loaded_vimexplorer = 1

" Default configuration
if !exists('g:vimexplorer_show_hidden')
  let g:vimexplorer_show_hidden = 0
endif

if !exists('g:vimexplorer_win_height')
  let g:vimexplorer_win_height = 20
endif

if !exists('g:vimexplorer_detail')
  let g:vimexplorer_detail = 0
endif

if !exists('g:vimexplorer_show_header')
  let g:vimexplorer_show_header = 0
endif

call vimexplorer#state#Load()

" Commands
" :VimExplorer [dir]   open explorer for [dir]
command! -nargs=? -complete=dir VimExplorer call vimexplorer#Open(<q-args>)

" :VimExplorerCwd      open explorer for Vim's cwd
command! VimExplorerCwd call vimexplorer#Open(getcwd())

function! s:ReadDirectory() abort
  " A directory queued earlier may have been replaced by a file.
  if !isdirectory(bufname('%'))
    execute 'autocmd! VimExplorer BufReadCmd <buffer=' . bufnr('%') . '>'
    edit!
  endif
endfunction

function! s:WatchDirectory(bufnr) abort
  if isdirectory(bufname(a:bufnr))
    " Skip Vim's native file read for directory buffers. BufEnter then
    " opens the explorer through the normal directory navigation path.
    let l:event = 'VimExplorer BufReadCmd <buffer=' . a:bufnr . '>'
    execute 'autocmd! ' . l:event
    execute 'autocmd ' . l:event . ' ++nested call <SID>ReadDirectory()'
  endif
endfunction

function! s:OpenDirectory() abort
  let l:path = bufname('%')
  if !isdirectory(l:path)
    return
  endif
  " :edit on a cached directory can print file info after BufEnter.
  if stridx(&shortmess, 'F') == -1 && exists('*timer_start')
    set shortmess+=F
    call timer_start(0, {_ -> execute('set shortmess-=F')})
  endif
  call vimexplorer#Open(l:path)
endfunction

function! s:PreferVimExplorer() abort
  if exists('g:loaded_netrwPlugin') && exists('#FileExplorer#BufEnter')
    " Keep explicit netrw commands available while owning directory opens.
    autocmd! FileExplorer BufEnter
  endif
endfunction

augroup VimExplorer
  autocmd!
  autocmd VimEnter * call <SID>PreferVimExplorer()
  autocmd BufAdd * call <SID>WatchDirectory(str2nr(expand('<abuf>')))
  autocmd BufWriteCmd vimexplorer://* call vimexplorer#Save()
  autocmd BufEnter    vimexplorer://* call vimexplorer#Refresh()
  autocmd BufWipeout vimexplorer://* call vimexplorer#Forget(str2nr(expand('<abuf>')))
  autocmd BufEnter * call <SID>OpenDirectory()
  autocmd BufEnter,WinEnter * if &filetype ==# 'vimexplorer' || exists('w:vimexplorer_bar') | call vimexplorer#UpdateWindowBar() | endif
  autocmd DirChanged * call vimexplorer#UpdateWindowBars()
augroup END

" Vim creates buffers for command-line arguments before loading plugins.
for s:buffer in getbufinfo()
  call s:WatchDirectory(s:buffer.bufnr)
endfor

call s:PreferVimExplorer()
