" autoload/vimexplorer.vim

" Every rendered entry carries an ID that travels with ordinary Vim yanks,
" deletes and puts. A new line without an ID represents a new object.
let s:state = {}
let s:entries = {}
let s:path_ids = {}
let s:next_id = 1
let s:hint = '" [<CR>] open  [-] up  [gh] hidden  [gd] detail  [?] help'

function! vimexplorer#Open(path) abort
  if a:path ==# ''
    let l:dir = get(get(s:state, bufnr('%'), {}), 'dir', expand('%:p:h'))
    if !isdirectory(l:dir)
      let l:dir = getcwd()
    endif
  else
    let l:dir = a:path
  endif
  if !isdirectory(l:dir)
    echoerr 'VimExplorer: not a directory: ' . l:dir
    return
  endif
  let l:dir = substitute(resolve(fnamemodify(l:dir, ':p')), '/\+$', '', '')
  let l:dir = empty(l:dir) ? '/' : l:dir
  let l:bufname = 'vimexplorer://' . l:dir
  let l:existing = bufnr('^' . escape(l:bufname, '\.^$~[*') . '$')
  if l:existing != -1
    execute 'silent hide buffer ' . l:existing
  else
    execute 'silent hide edit ' . fnameescape(l:bufname)
  endif
  if !has_key(s:state, bufnr('%'))
    call s:SetupBuffer(l:dir)
    call s:Render(bufnr('%'))
  endif
  call vimexplorer#UpdateWindowBar()
endfunction

function! vimexplorer#UpdateWindowBar() abort
  call vimexplorer#bar#Update(get(get(s:state, bufnr('%'), {}), 'dir', ''))
endfunction

function! vimexplorer#UpdateWindowBars() abort
  for l:window in getwininfo()
    if l:window.tabnr == tabpagenr() && getbufvar(l:window.bufnr, '&filetype') ==# 'vimexplorer'
      call win_execute(l:window.winid, 'call vimexplorer#UpdateWindowBar()')
    endif
  endfor
endfunction

function! vimexplorer#ChangeDirectory() abort
  let l:dir = get(get(s:state, bufnr('%'), {}), 'dir', '')
  if !empty(l:dir)
    execute 'silent cd ' . fnameescape(l:dir)
  endif
endfunction

function! s:Fail(message) abort
  throw 'VimExplorer: ' . a:message
endfunction

function! s:Join(dir, name) abort
  return a:dir . (a:dir ==# '/' ? '' : '/') . a:name
endfunction

function! s:ParseRow(line, dir) abort
  if empty(a:line) || a:line ==# '" ' . a:dir || a:line ==# s:hint
    return {}
  endif
  let l:marker = matchstr(a:line, '^/\d\+ ')
  if empty(l:marker)
    let l:name = a:line
  else
    let l:name = substitute(strpart(a:line, strlen(l:marker)), '^[-dl][rwxstST-]\{9}  .\{6}  ', '', '')
  endif
  let l:directory = l:name =~# '/$'
  let l:name = substitute(l:name, '/$', '', '')
  return {'id': strpart(l:marker, 1, max([0, strlen(l:marker) - 2])),
        \ 'name': l:name, 'directory': l:directory}
endfunction

function! s:BuildPlan(buffers) abort
  let l:destinations = {}
  let l:removed = {}
  let l:occupied = {}
  let l:creates = []
  for l:buf in a:buffers
    let l:st = s:state[l:buf]
    let l:kept = {}
    let l:line_number = 0
    for l:line in getbufline(l:buf, 1, '$')
      let l:line_number += 1
      let l:row = s:ParseRow(l:line, l:st.dir)
      if empty(l:row)
        continue
      endif
      if empty(l:row.name) || l:row.name =~# '^/\|[\r\n]\|\%(^\|/\)\.\.\?\%(/\|$\)\|//$\|//'
        call s:Fail('invalid entry in ' . l:st.dir . ' on line ' . l:line_number)
      endif
      let l:target = s:Join(l:st.dir, l:row.name)
      if has_key(l:occupied, l:target)
        call s:Fail('duplicate destination: ' . l:target)
      endif
      let l:occupied[l:target] = 1
      if empty(l:row.id)
        call add(l:creates, {'kind': l:row.directory ? 'mkdir' : 'create', 'dst': l:target})
      elseif !has_key(s:entries, l:row.id)
        call s:Fail('unknown entry ID on line ' . l:line_number . ' in ' . l:st.dir)
      elseif s:entries[l:row.id].path ==# l:target
        let l:kept[l:row.id] = 1
      else
        if !has_key(l:destinations, l:row.id)
          let l:destinations[l:row.id] = []
        endif
        call add(l:destinations[l:row.id], l:target)
      endif
    endfor
    for l:id in l:st.ids
      if !has_key(l:kept, l:id)
        let l:removed[l:id] = 1
      endif
    endfor
  endfor

  let l:copies = []
  let l:moves = []
  let l:deletes = []
  for l:id in sort(keys(l:destinations))
    let l:entry = s:entries[l:id]
    let l:targets = l:destinations[l:id]
    if has_key(l:removed, l:id)
      let l:dst = remove(l:targets, -1)
      call add(l:moves, {'kind': 'move', 'src': l:entry.path, 'dst': l:dst, 'type': l:entry.type})
      call remove(l:removed, l:id)
    endif
    for l:dst in l:targets
      call add(l:copies, {'kind': 'copy', 'src': l:entry.path, 'dst': l:dst, 'type': l:entry.type})
    endfor
  endfor
  for l:id in sort(keys(l:removed))
    let l:entry = s:entries[l:id]
    call add(l:deletes, {'kind': 'delete', 'src': l:entry.path, 'type': l:entry.type})
  endfor
  " Copy while the original still exists. An explicit directory creation
  " precedes implicit parents made by file creation and copy/move.
  let l:directories = filter(copy(l:creates), 'v:val.kind ==# "mkdir"')
  call sort(l:directories, {a, b -> strlen(a.dst) - strlen(b.dst)})
  return l:directories + l:copies + l:moves + filter(l:creates, 'v:val.kind ==# "create"') + l:deletes
endfunction

function! s:CheckOperation(op) abort
  if has_key(a:op, 'src') && getftype(a:op.src) !=# a:op.type
    call s:Fail('source changed on disk: ' . a:op.src)
  endif
  if !has_key(a:op, 'dst')
    return
  endif
  if getftype(a:op.dst) !=# ''
    call s:Fail('destination already exists: ' . a:op.dst)
  endif
  let l:parent = fnamemodify(a:op.dst, ':h')
  while getftype(l:parent) ==# ''
    let l:parent = fnamemodify(l:parent, ':h')
  endwhile
  if getftype(l:parent) !=# 'dir' || resolve(l:parent) !=# l:parent
    call s:Fail('destination parent is not a real directory: ' . l:parent)
  endif
endfunction

function! s:ValidatePlan(plan) abort
  let l:targets = {}
  for l:op in a:plan
    call s:CheckOperation(l:op)
    if has_key(l:op, 'dst')
      let l:targets[l:op.dst] = l:op.kind ==# 'mkdir' || get(l:op, 'type', '') ==# 'dir'
    endif
  endfor
  for l:op in a:plan
    if has_key(l:op, 'dst')
      let l:parent = fnamemodify(l:op.dst, ':h')
      while l:parent !=# '/'
        if has_key(l:targets, l:parent) && !l:targets[l:parent]
          call s:Fail('destination parent is also planned as a file: ' . l:parent)
        endif
        let l:parent = fnamemodify(l:parent, ':h')
      endwhile
    endif
    if get(l:op, 'type', '') ==# 'dir'
      for l:other in a:plan
        if stridx(get(l:other, 'dst', ''), l:op.src . '/') == 0
              \ || stridx(get(l:other, 'src', ''), l:op.src . '/') == 0
          call s:Fail('overlapping operations inside directory: ' . l:op.src)
        endif
      endfor
    endif
  endfor
endfunction

function! s:Run(command, args) abort
  let l:output = system(a:command . ' ' . join(map(copy(a:args), 'shellescape(v:val)'), ' '))
  if v:shell_error
    call s:Fail(empty(l:output) ? a:command . ' failed: ' . join(a:args, ' ') : trim(l:output))
  endif
endfunction

function! s:Apply(op) abort
  call s:CheckOperation(a:op)
  if a:op.kind ==# 'delete'
    if delete(a:op.src, a:op.type ==# 'dir' ? 'rf' : '') != 0
      call s:Fail('could not delete: ' . a:op.src)
    endif
    return
  endif
  let l:parent = fnamemodify(a:op.dst, ':h')
  if !isdirectory(l:parent) && mkdir(l:parent, 'p') == 0
    call s:Fail('could not create parent: ' . l:parent)
  endif
  if a:op.kind ==# 'mkdir'
    if mkdir(a:op.dst) == 0
      call s:Fail('could not create directory: ' . a:op.dst)
    endif
  elseif a:op.kind ==# 'create'
    " Noclobber protects files created after the directory was read.
    call s:Run('/bin/sh -c', ['set -C; : > "$1"', 'vimexplorer', a:op.dst])
  elseif a:op.kind ==# 'copy'
    call s:Run('cp -pPRn', [a:op.src, a:op.dst])
    if getftype(a:op.dst) !=# a:op.type
      call s:Fail('could not copy: ' . a:op.src . ' -> ' . a:op.dst)
    endif
  else
    call s:Run('mv -n', [a:op.src, a:op.dst])
    if getftype(a:op.src) !=# '' || getftype(a:op.dst) !=# a:op.type
      call s:Fail('could not move: ' . a:op.src . ' -> ' . a:op.dst)
    endif
  endif
endfunction

function! s:RenameFileBuffers(op) abort
  let l:original = bufnr('%')
  let l:view = winsaveview()
  try
    for l:info in getbufinfo({'bufloaded': 1})
      if empty(l:info.name) || getbufvar(l:info.bufnr, '&buftype') !=# ''
        continue
      endif
      if l:info.name ==# a:op.src
            \ || (a:op.type ==# 'dir' && stridx(l:info.name, a:op.src . '/') == 0)
        let l:new = a:op.dst . strpart(l:info.name, strlen(a:op.src))
        execute 'noautocmd keepalt keepjumps hide buffer ' . l:info.bufnr
        execute 'noautocmd keepalt file ' . fnameescape(l:new)
      endif
    endfor
  finally
    if bufnr('%') != l:original
      execute 'noautocmd keepalt keepjumps hide buffer ' . l:original
      call winrestview(l:view)
    endif
  endtry
endfunction

function! s:Describe(op) abort
  if has_key(a:op, 'src') && has_key(a:op, 'dst')
    return a:op.kind . ' ' . a:op.src . ' -> ' . a:op.dst
  endif
  return a:op.kind . ' ' . get(a:op, 'dst', get(a:op, 'src', ''))
endfunction

function! vimexplorer#Save() abort
  let l:buffers = filter(map(keys(s:state), 'str2nr(v:val)'), 'bufloaded(v:val) && getbufvar(v:val, "&modified")')
  let l:current = bufnr('%')
  let l:selected = ''
  if index(l:buffers, l:current) >= 0
    let l:row = s:ParseRow(getline('.'), s:state[l:current].dir)
    " A nested creation is shown as its first component in this directory.
    let l:selected = get(split(get(l:row, 'name', ''), '/'), 0, '')
  endif
  let l:applied = 0
  try
    let l:plan = s:BuildPlan(l:buffers)
    call s:ValidatePlan(l:plan)
    if !empty(l:plan)
      let l:preview = join(map(copy(l:plan), 's:Describe(v:val)'), "\n")
      redraw
      echo "VimExplorer changes:\n" . l:preview . "\nApply all changes? [y/N]"
      let l:choice = getcharstr()
      redraw!
      if l:choice !=? 'y'
        echomsg 'VimExplorer: canceled; pending edits kept'
        return
      endif
      call s:ValidatePlan(l:plan)
      for l:op in l:plan
        call s:Apply(l:op)
        let l:applied += 1
        if l:op.kind ==# 'move'
          call s:RenameFileBuffers(l:op)
        endif
      endfor
    endif
    for l:buf in l:buffers
      call s:Render(l:buf, l:buf == l:current ? l:selected : '')
    endfor
  catch
    let l:message = v:exception
    if l:applied > 0
      let l:message .= printf(' (%d operation(s) already applied; review disk before retrying)', l:applied)
    endif
    echoerr l:message
  endtry
endfunction

function! vimexplorer#Refresh() abort
  let l:bufnr = bufnr('%')
  if has_key(s:state, l:bufnr) && !&l:modified
    call s:Render(l:bufnr)
  endif
endfunction

function! vimexplorer#Forget(bufnr) abort
  if has_key(s:state, a:bufnr)
    call remove(s:state, a:bufnr)
  endif
endfunction

function! vimexplorer#Enter() abort
  let l:bufnr = bufnr('%')
  if !has_key(s:state, l:bufnr)
    return
  endif
  let l:dir = s:state[l:bufnr].dir
  let l:name = s:NameUnderCursor()
  if l:name ==# ''
    return
  endif

  let l:target = s:Join(l:dir, l:name)

  if isdirectory(l:target)
    call vimexplorer#Open(l:target)
  elseif filereadable(l:target)
    execute 'edit ' . fnameescape(l:target)
  else
    echohl WarningMsg
    echo 'VimExplorer: not found: ' . l:target
    echohl None
  endif
endfunction

function! vimexplorer#OpenExternal() abort
  let l:bufnr = bufnr('%')
  if !has_key(s:state, l:bufnr)
    return
  endif
  let l:name = s:NameUnderCursor()
  if l:name ==# ''
    return
  endif
  let l:target = s:Join(s:state[l:bufnr].dir, l:name)
  let l:opener = has('macunix') ? 'open' : 'xdg-open'
  let l:out = system(l:opener . ' ' . shellescape(l:target))
  if v:shell_error !=# 0
    echohl ErrorMsg
    echo 'VimExplorer: failed to open: ' . l:target . "\n" . l:out
    echohl None
  endif
endfunction

function! vimexplorer#Up() abort
  let l:bufnr = bufnr('%')
  if !has_key(s:state, l:bufnr)
    return
  endif
  let l:dir = s:state[l:bufnr].dir
  let l:parent = fnamemodify(l:dir, ':h')
  if l:parent ==# l:dir
    echo 'VimExplorer: already at root'
    return
  endif
  call vimexplorer#Open(l:parent)
endfunction

function! s:ToggleView(option) abort
  let l:current = bufnr('%')
  if !has_key(s:state, l:current)
    return
  endif
  if &l:modified
    echo 'VimExplorer: save your edits before changing the view'
    return
  endif

  let l:selected = s:NameUnderCursor()
  let g:[a:option] = !g:[a:option]
  call vimexplorer#state#Save(a:option)
  for l:buf in map(keys(s:state), 'str2nr(v:val)')
    if bufloaded(l:buf) && !getbufvar(l:buf, '&modified')
      call s:Render(l:buf, l:buf == l:current ? l:selected : '')
    endif
  endfor
endfunction

function! vimexplorer#ToggleHidden() abort
  call s:ToggleView('vimexplorer_show_hidden')
endfunction

function! vimexplorer#ToggleDetail() abort
  call s:ToggleView('vimexplorer_detail')
endfunction

function! vimexplorer#CopyPath() abort
  let l:bufnr = bufnr('%')
  if !has_key(s:state, l:bufnr)
    return
  endif
  let l:name = s:NameUnderCursor()
  if l:name ==# ''
    return
  endif
  let l:path = s:Join(s:state[l:bufnr].dir, l:name)
  call setreg('"', l:path)

  for [l:available, l:command] in [
        \ [!empty($WAYLAND_DISPLAY) && executable('wl-copy'), 'wl-copy'],
        \ [!empty($DISPLAY) && executable('xclip'), 'xclip -selection clipboard'],
        \ [!empty($DISPLAY) && executable('xsel'), 'xsel --clipboard --input'],
        \ [executable('pbcopy'), 'pbcopy']]
    if l:available
      call system(l:command, l:path)
      if v:shell_error ==# 0
        echo 'Copied: ' . l:path
        return
      endif
    endif
  endfor

  if vimexplorer#clipboard#CopyWithEditor(l:path)
    echo 'Copied: ' . l:path
    return
  endif

  if executable('base64')
    let l:encoded = system('base64', l:path)
    if v:shell_error ==# 0
      let l:sequence = "\e]52;c;" . substitute(l:encoded, '\_s', '', 'g') . "\x07"
      if !empty($TMUX)
        let l:sequence = "\ePtmux;" . substitute(l:sequence, "\e", "\e\e", 'g') . "\e\\"
      endif
      try
        " Write directly to the terminal, even when messages are redirected.
        if writefile([l:sequence], '/dev/tty', 'bS') ==# 0
          echo 'Sent to terminal clipboard (OSC 52): ' . l:path
          return
        endif
      catch
        " No controlling terminal (for example, a headless session).
      endtry
    endif
  endif

  echohl WarningMsg
  echo 'VimExplorer: clipboard unavailable; path kept in unnamed register: ' . l:path
  echohl None
endfunction

function! s:SetupBuffer(dir) abort
  let l:bufnr = bufnr('%')

  setlocal buftype=acwrite  " writes handled by BufWriteCmd
  setlocal bufhidden=hide
  setlocal noswapfile
  setlocal filetype=vimexplorer
  setlocal nolist
  setlocal nowrap
  setlocal conceallevel=2 concealcursor=nvic
  setlocal nobuflisted
  setlocal statusline=%!vimexplorer#StatusLine()

  if !has_key(s:state, l:bufnr)
    let s:state[l:bufnr] = {}
  endif
  let s:state[l:bufnr].dir           = a:dir
  let s:state[l:bufnr].ids           = []

  nnoremap <buffer> <silent> <CR>   :call vimexplorer#Enter()<CR>
  nnoremap <buffer> <silent> gx     :call vimexplorer#OpenExternal()<CR>
  nnoremap <buffer> <silent> -      :call vimexplorer#Up()<CR>
  nnoremap <buffer> <silent> <BS>   :call vimexplorer#Up()<CR>
  nnoremap <buffer> <silent> gh     :call vimexplorer#ToggleHidden()<CR>
  nnoremap <buffer> <silent> gd     :call vimexplorer#ToggleDetail()<CR>
  nnoremap <buffer> <silent> R      :call vimexplorer#Refresh()<CR>
  nnoremap <buffer> <silent> ?      :call vimexplorer#Help()<CR>
  nnoremap <buffer> <silent> gcp    :call vimexplorer#CopyPath()<CR>
  nnoremap <buffer> <silent> <leader>cd :call vimexplorer#ChangeDirectory()<CR>
endfunction

function! s:Render(bufnr, ...) abort
  if !has_key(s:state, a:bufnr)
    return
  endif

  let l:st      = s:state[a:bufnr]
  let l:dir     = l:st.dir
  let l:detail  = g:vimexplorer_detail
  let l:show_h  = g:vimexplorer_show_hidden

  if !isdirectory(l:dir)
    return
  endif
  let l:lines = g:vimexplorer_show_header ? ['" ' . l:dir, s:hint, ''] : []
  let l:ids = []
  let l:selected = get(a:000, 0, '')
  let l:position = []
  for l:entry in s:ReadDir(l:dir, l:show_h)
    let l:id = get(s:path_ids, l:entry.path, '')
    if empty(l:id) || s:entries[l:id].type !=# l:entry.type
      let l:id = string(s:next_id)
      let s:next_id += 1
      let s:path_ids[l:entry.path] = l:id
      let s:entries[l:id] = l:entry
    endif
    call add(l:ids, l:id)
    let l:line = '/' . l:id . ' ' . s:FormatEntry(l:entry, l:detail)
    call add(l:lines, l:line)
    if l:entry.name ==# l:selected
      let l:position = [len(l:lines), strlen(l:line) - strlen(l:entry.name) - l:entry.is_dir + 1]
    endif
  endfor

  let l:modifiable = getbufvar(a:bufnr, '&modifiable')
  call setbufvar(a:bufnr, '&modifiable', 1)
  call setbufline(a:bufnr, 1, empty(l:lines) ? [''] : l:lines)
  call deletebufline(a:bufnr, max([1, len(l:lines)]) + 1, '$')
  call setbufvar(a:bufnr, '&modified', 0)
  call setbufvar(a:bufnr, '&modifiable', l:modifiable)
  let l:st.ids = l:ids
  if !empty(l:position) && a:bufnr == bufnr('%')
    call cursor(l:position)
  endif
endfunction

function! s:ReadDir(dir, show_hidden) abort
  " Use readdir() not glob() — glob breaks on names with [ ] { } *
  let l:names = readdir(a:dir)
  if !a:show_hidden
    let l:names = filter(l:names, 'v:val[0] !=# "."')
  endif

  let l:entries = []
  for l:name in l:names
    if l:name ==# '' || l:name =~# '[\r\n]'
      continue
    endif
    let l:path = s:Join(a:dir, l:name)
    let l:is_dir = isdirectory(l:path)
    let l:entry  = {
          \ 'name':   l:name,
          \ 'path':   l:path,
          \ 'is_dir': l:is_dir,
          \ 'type': getftype(l:path),
          \ 'size':   l:is_dir ? '' : s:HumanSize(getfsize(l:path)),
          \ 'perms':  s:FilePerms(l:path),
          \ }
    call add(l:entries, l:entry)
  endfor

  call sort(l:entries, function('s:CompareEntries'))
  return l:entries
endfunction

function! s:FormatEntry(entry, detail) abort
  let l:suffix = a:entry.is_dir ? '/' : ''
  let l:name   = a:entry.name . l:suffix

  if a:detail
    let l:size  = printf('%6s', a:entry.size)
    let l:perms = a:entry.perms
    return l:perms . '  ' . l:size . '  ' . l:name
  else
    return l:name
  endif
endfunction

function! s:NameUnderCursor() abort
  let l:row = s:ParseRow(getline('.'), s:state[bufnr('%')].dir)
  return get(l:row, 'name', '')
endfunction

function! s:CompareEntries(a, b) abort
  if a:a.is_dir && !a:b.is_dir | return -1 | endif
  if !a:a.is_dir && a:b.is_dir | return  1 | endif
  let l:la = tolower(a:a.name)
  let l:lb = tolower(a:b.name)
  return l:la ==# l:lb ? 0 : l:la <# l:lb ? -1 : 1
endfunction

function! s:HumanSize(bytes) abort
  if a:bytes < 0
    return '?'
  elseif a:bytes < 1024
    return a:bytes . 'B'
  elseif a:bytes < 1024 * 1024
    return (a:bytes / 1024) . 'K'
  elseif a:bytes < 1024 * 1024 * 1024
    return (a:bytes / 1024 / 1024) . 'M'
  else
    return (a:bytes / 1024 / 1024 / 1024) . 'G'
  endif
endfunction

function! s:FilePerms(path) abort
  let l:perms = getfperm(a:path)
  if l:perms ==# ''
    return '----------'
  endif
  if getftype(a:path) ==# 'link'
    return 'l' . l:perms
  elseif isdirectory(a:path)
    return 'd' . l:perms
  else
    return '-' . l:perms
  endif
endfunction

function! vimexplorer#StatusLine() abort
  let l:bufnr = bufnr('%')
  if !has_key(s:state, l:bufnr)
    return ''
  endif
  let l:path = fnamemodify(s:state[l:bufnr].dir, ':~')
  return substitute(l:path, '%', '%%', 'g')
endfunction

function! vimexplorer#Help() abort
  echo ''
  echo 'VimExplorer key bindings'
  echo '────────────────────────'
  echo '<CR>    Open file / enter directory'
  echo 'gx      Open entry with the system opener'
  echo '-       Go up one directory'
  echo '<BS>    Go up one directory'
  echo 'gh      Toggle hidden files'
  echo 'gd      Toggle detail mode (size + perms)'
  echo 'R       Refresh listing'
  echo 'gcp     Copy absolute path to clipboard'
  echo '<leader>cd  Change the working directory to this folder'
  echo ':w      Apply pending renames / deletions / creations / moves / copies'
  echo '?       Show this help'
  echo ''
  echo 'Editing:'
  echo '  Rename  - change the filename on its line, then :w'
  echo '  Delete  - dd to delete the line, then :w (confirmation prompt)'
  echo '  Create  - add a new line with the name, then :w (confirmation prompt)'
  echo '            end name with / to create a directory'
  echo '            nested paths are supported: new_dir/file.txt'
  echo '  Yank    - yy to copy a file name, paste in another explorer buffer'
  echo '            then :w in the destination to copy the file'
  echo '  Move    - dd to cut a file name, paste in another explorer buffer'
  echo '            then :w in the destination to move the file'
endfunction
