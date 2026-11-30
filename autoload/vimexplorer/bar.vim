let s:winbar = '%!vimexplorer#bar#Render()'

function! vimexplorer#bar#Render() abort
  let l:window = get(g:, 'statusline_winid', win_getid())
  return '%#StatusLine#' . substitute(getwinvar(l:window, 'vimexplorer_bar_title', ' '), '%', '%%', 'g')
endfunction

function! vimexplorer#bar#Update(dir) abort
  let l:path = a:dir ==# '/' ? '/' : a:dir . '/'
  let l:title = empty(a:dir) ? '' : fnamemodify(l:path, ':.')
  let l:label = empty(l:title) ? ' ' : strtrans(l:title)
  if exists('+winbar')
    if empty(a:dir)
      if exists('w:vimexplorer_bar')
        let &l:winbar = w:vimexplorer_bar
        unlet w:vimexplorer_bar w:vimexplorer_bar_title
      endif
    else
      if !exists('w:vimexplorer_bar')
        let w:vimexplorer_bar = &l:winbar ==# s:winbar ? '' : &l:winbar
      endif
      let w:vimexplorer_bar_title = l:label
      let &l:winbar = s:winbar
    endif
    return
  endif
  if !has('menu')
    return
  endif

  let l:menu = empty(a:dir) ? '' : 'WinBar.' . escape(substitute(l:label, '&', '&&', 'g'), ' .\|"')
  if exists('w:vimexplorer_bar') && w:vimexplorer_bar !=# l:menu
    execute 'silent! nunmenu ' . w:vimexplorer_bar
    unlet w:vimexplorer_bar
  endif
  if !empty(l:menu) && !exists('w:vimexplorer_bar')
    execute 'nnoremenu ' . l:menu . ' <Nop>'
    let w:vimexplorer_bar = l:menu
  endif
endfunction
