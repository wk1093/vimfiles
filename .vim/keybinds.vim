"
"
" Main Stuff
"
"
nnoremap <C-h> <C-w>h
nnoremap <C-j> <C-w>j
nnoremap <C-k> <C-w>k
nnoremap <C-l> <C-w>l

nnoremap <C-Up>    :resize +2<CR>
nnoremap <C-Down>  :resize -2<CR>
nnoremap <C-Left>  :vertical resize -2<CR>
nnoremap <C-Right> :vertical resize +2<CR>

nnoremap <leader>n :noh<CR>

nnoremap <leader>rn :set rnu!<CR>

nnoremap <leader>v :vsplit<CR>
nnoremap <leader>h :split<CR>

nnoremap <leader>x :close<CR>

nnoremap <leader>e :Fern . -reveal=%<CR>

nnoremap <leader>f :Files<CR>

nnoremap <leader>g :Termdebug<CR><C-W>l<C-W>H

nnoremap <leader>j :bp<CR>
nnoremap <leader>k :bn<CR>

nnoremap <leader>ss :mksession! Session.vim<CR>
nnoremap <leader>ls :source Session.vim<CR>

nnoremap <leader>qs :mksession! Session.vim \| wqa<CR>
nnoremap <leader>qq :wqa<CR>

nnoremap <Tab> :bn<CR>
nnoremap <S-Tab> :bp<CR>

tnoremap <Esc> <C-\><C-n>
inoremap ;; <Esc>A;<CR>
inoremap {{ <Esc>A {<CR>

nnoremap <leader>d :Fern . -drawer -reveal=%<CR>

nnoremap gd :ALEGoToDefinition<CR>
nnoremap gr :ALEFindReferences<CR>
nnoremap K :ALEHover<CR>
nnoremap <Leader>bd :bprevious<bar>bdelete #<CR>

nnoremap <Leader>t :botright terminal ++rows=15<CR>

"
"
" Build and Run Command
" 
"
"

let s:term_buf = -1

function! s:OnBuildExit(job, status) abort
  if a:status == 0
    let l:buf = s:term_buf
    call timer_start(600, {-> bufexists(l:buf) ? execute('bwipeout! ' . l:buf) : ''})
    echohl MoreMsg
    echom 'Build succeeded! (exit code 0)'
    echohl None
  endif
endfunction

function! s:RunInSplit(cmd, autoclose) abort
  if s:term_buf != -1 && bufexists(s:term_buf)
    execute 'bwipeout! ' . s:term_buf
  endif

  let l:runner = 'printf "$ %s\n" "$1"; eval "$1"; code=$?; printf "\nExited with code %d\n" "$code"; exit "$code"'
  let l:opts = { 'curwin': 1 }
  if a:autoclose
    let l:opts.exit_cb = function('s:OnBuildExit')
  endif

  botright 15new
  let s:term_buf = term_start(['bash', '-c', l:runner, '_', a:cmd], l:opts)
  nnoremap <buffer> q :bwipeout!<CR>
endfunction

function! s:FindExecutable() abort
  let l:proj = fnamemodify(getcwd(), ':t')
  let l:candidates = [
        \ './' . l:proj,
        \ './build/' . l:proj,
        \ './bin/' . l:proj,
        \ './main',
        \ './build/main',
        \ './a.out',
        \ ]

  for l:c in l:candidates
    if !isdirectory(l:c) && executable(l:c)
      return l:c
    endif
  endfor

  " Fallback: find the most recently modified executable in ., build/, or bin/
  let l:files = glob('./*', 0, 1) + glob('./build/*', 0, 1) + glob('./bin/*', 0, 1)
  let l:bins = []
  for l:f in l:files
    let l:name = fnamemodify(l:f, ':t')
    if !isdirectory(l:f) && executable(l:f) && l:name !~# '^\(nob\|nob\.old\)$' && l:name !~# '\.\(sh\|py\)$'
      call add(l:bins, l:f)
    endif
  endfor

  if !empty(l:bins)
    call sort(l:bins, {a, b -> getftime(b) - getftime(a)})
    return l:bins[0]
  endif

  return ''
endfunction

function! ProjectBuild() abort
  let l:cmd = ''

  if filereadable('.vbuild')
    let l:cmd = 'bash ./.vbuild'
  elseif executable('./nob')
    let l:cmd = './nob'
  elseif filereadable('nob.c')
    let l:cmd = 'cc -o nob nob.c && ./nob'
  elseif filereadable('CMakeLists.txt')
    let l:cmd = isdirectory('build') ? 'cmake --build build' : 'cmake -B build && cmake --build build'
  elseif filereadable('Makefile') || filereadable('makefile')
    let l:cmd = 'make'
  else
    echohl WarningMsg
    echom 'No build system detected (.vbuild, nob, CMakeLists.txt, Makefile)'
    echohl None
    return
  endif

  call s:RunInSplit(l:cmd, 1)
endfunction

function! ProjectRun() abort
  let l:cmd = ''

  if filereadable('.vrun')
    let l:cmd = 'bash ./.vrun'
  else
    let l:cmd = s:FindExecutable()
  endif

  if empty(l:cmd)
    echohl WarningMsg
    echom 'No executable found (add a .vrun file to specify one)'
    echohl None
    return
  endif

  call s:RunInSplit(l:cmd, 0)
endfunction

nnoremap <Leader>a :call ProjectBuild()<CR>
nnoremap <Leader>r :call ProjectRun()<CR>
