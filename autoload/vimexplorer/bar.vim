function! vimexplorer#bar#Update(dir) abort
  let l:title = empty(a:dir) || a:dir ==# '/' ? a:dir : fnamemodify(a:dir, ':t') . '/'
  if exists('+winbar')
    if empty(l:title)
      if exists('w:vimexplorer_bar')
        let &l:winbar = w:vimexplorer_bar
        unlet w:vimexplorer_bar
      endif
    else
      if !exists('w:vimexplorer_bar')
        let w:vimexplorer_bar = &l:winbar
      endif
      let &l:winbar = '%#StatusLine#' . substitute(strtrans(l:title), '%', '%%', 'g')
    endif
    return
  endif
  if !has('menu')
    return
  endif

  let l:menu = empty(l:title) ? '' : 'WinBar.' . escape(substitute(strtrans(l:title), '&', '&&', 'g'), ' .\|"')
  if exists('w:vimexplorer_bar') && w:vimexplorer_bar !=# l:menu
    execute 'silent! nunmenu ' . w:vimexplorer_bar
    unlet w:vimexplorer_bar
  endif
  if !empty(l:menu) && !exists('w:vimexplorer_bar')
    execute 'nnoremenu ' . l:menu . ' <Nop>'
    let w:vimexplorer_bar = l:menu
  endif
endfunction
