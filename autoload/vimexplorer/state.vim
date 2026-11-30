let s:files = {'vimexplorer_show_hidden': 'show-hidden', 'vimexplorer_detail': 'detail'}

function! s:StateDir() abort
  return (empty($XDG_STATE_HOME) ? expand('~/.local/state') : $XDG_STATE_HOME) . '/vimexplorer'
endfunction

function! vimexplorer#state#Load() abort
  let l:dir = s:StateDir()
  for [l:option, l:file] in items(s:files)
    let l:path = l:dir . '/' . l:file
    if filereadable(l:path)
      try
        let l:value = get(readfile(l:path, '', 1), 0, '')
        if l:value ==# '0' || l:value ==# '1'
          let g:[l:option] = str2nr(l:value)
        endif
      catch /^Vim\%((\a\+)\)\=:E/
        " An unavailable preference falls back to the vimrc value.
      endtry
    endif
  endfor
endfunction

function! vimexplorer#state#Save(option) abort
  let l:dir = s:StateDir()
  let l:path = l:dir . '/' . s:files[a:option]
  " Keep the temporary file beside its destination for an atomic rename.
  " Separate files let different editors save different settings independently.
  let l:temp = l:path . '.' . getpid() . '.tmp'
  try
    if !isdirectory(l:dir)
      call mkdir(l:dir, 'p', 0700)
    endif
    if writefile([g:[a:option] ? '1' : '0'], l:temp, 's') != 0
          \ || rename(l:temp, l:path) != 0
      throw 'VimExplorer: could not save preference'
    endif
  catch
    echohl WarningMsg
    echomsg 'VimExplorer: could not save preference to ' . l:path
    echohl None
  finally
    call delete(l:temp)
  endtry
endfunction
