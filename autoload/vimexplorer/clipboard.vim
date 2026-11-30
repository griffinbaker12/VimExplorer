function! vimexplorer#clipboard#CopyWithEditor(path) abort
  if has('nvim') ? has('clipboard') : has('clipboard_working')
    try
      return setreg('+', a:path) ==# 0 && getreg('+') ==# a:path
    catch
      " An unavailable provider must not prevent terminal fallback.
    endtry
  endif
  return 0
endfunction
