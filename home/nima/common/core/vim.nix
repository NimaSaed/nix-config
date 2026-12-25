{ config, pkgs, ... }:

{
  home.activation.createVimUndoDir = config.lib.dag.entryAfter [ "writeBoundary" ] ''
    run mkdir -p "${config.xdg.stateHome}/nvim/undo"
  '';

  programs.neovim = {
    enable = true;
    defaultEditor = true;
    vimAlias = true;
    viAlias = true;

    # No plugins use the Ruby or Python remote-plugin providers
    withRuby = false;
    withPython3 = false;

    # Node.js runtime needed by markdown-preview.nvim's preview server
    extraPackages = with pkgs; [ nodejs ];

    plugins = with pkgs.vimPlugins; [
      # To align text using tabs automatically
      tabular

      # Use gx to open links in browser
      open-browser-vim

      # Render markdown inline in the buffer (read mode, toggle with <leader>r)
      render-markdown-nvim

      # Live markdown preview in the browser (<leader>v)
      markdown-preview-nvim

      # Treesitter: accurate syntax highlighting for all used languages
      (nvim-treesitter.withPlugins (p: with p; [
        markdown
        markdown_inline
        nix
        bash
        yaml
        json
        dockerfile
        lua
        gitcommit
        diff
        toml
      ]))
    ];

    initLua = ''
      -- nvim-treesitter's `main` branch dropped nvim-treesitter.configs;
      -- highlighting is now native Neovim, started per filetype.
      vim.api.nvim_create_autocmd('FileType', {
        pattern = { 'markdown', 'nix', 'sh', 'yaml', 'json', 'dockerfile', 'lua', 'gitcommit', 'diff', 'toml' },
        callback = function() vim.treesitter.start() end,
      })
    '';

    extraConfig = ''
      " vim:foldmethod=marker:foldlevel=0

      " Settings (migrated from programs.vim.settings) {{{

      set number
      set relativenumber
      set tabstop=2
      set shiftwidth=2
      set expandtab
      set undofile
      set undodir=${config.xdg.stateHome}/nvim/undo//
      set ignorecase
      set smartcase
      set colorcolumn=80

      " }}}

      " General Setting {{{

      let mapleader = " "

      " Make backspace work
      set bs=2

      filetype plugin on
      set path+=**

      " Wrapped lines continue visually indented
      set breakindent

      " Search settings
      set incsearch
      set hlsearch
      set showmatch

      " Enhanced command-line completion menu
      set wildmenu

      " Set clipboard to be shared (unnamed=*, unnamedplus=+)
      set clipboard=unnamed,unnamedplus

      set encoding=utf-8

      " Base h/j/k/l remain available for discrete motions; Nav-layer arrows
      " provide repeatable movement without activating home-row modifiers.

      nnoremap <leader>w :write<CR>
      nnoremap <leader>q :quit<CR>

      " remove all white spaces at the end of lines when I save the file
      autocmd BufWritePre * %s/\s\+$//e

      " Splits open at the bottom and right
      set splitbelow splitright

      " Disables automatic commenting on newline
      autocmd FileType * setlocal formatoptions-=c formatoptions-=r formatoptions-=o

      " Bacon ipsum — :Ipsum or :3Ipsum (count = number of paragraphs)
      " (a command, not a 'ipsum' keymap, so it doesn't delay entering insert mode)
      function Ipsum(count) abort
          execute 'read !curl -s "https://baconipsum.com/api/?start-with-lorem=1&type=all-meat&format=text&paras=' . a:count . '"'
      endfunction
      command! -count=1 Ipsum call Ipsum(<count>)

      " Turn off the beep sounds
      set visualbell

      " }}}

      " Spelling {{{
      " Turn spelling on only when the file is .txt, .md or gitcommit
      augroup markdownSpell
          autocmd!
          autocmd FileType markdown setlocal spell
          autocmd FileType text setlocal spell
          autocmd FileType gitcommit setlocal spell
      augroup END
      set spelllang=en

      " Turn on spelling on/off
      map <leader>s :setlocal spell! spelllang=en <bar> call HighlighColor() <CR>

      " Do not check url spelling
      autocmd BufRead * syn match UrlNoSpell '\w\+:\/\/[^[:space:]]\+' contains=@NoSpell

      " }}}

      " Colors {{{

      autocmd VimEnter * call HighlighColor()

      function! HighlighColor()
          " enable syntax highlighting
          colorscheme habamax
          syntax enable
          highlight Normal guifg=NONE guibg=NONE ctermfg=NONE ctermbg=NONE


          " Numbers color — current line in Nebius lime (ANSI slot 11)
          highlight LineNr ctermfg=NONE ctermbg=NONE
          highlight CursorLineNr ctermfg=11 ctermbg=NONE

          " Menu color (auto complete) — muted surface (8), lime-selected (11)
          highlight Pmenu ctermfg=15 ctermbg=8
          highlight PmenuSel ctermfg=0 ctermbg=11

          " Status line (muted surface bar) and wild menu (lime selection)
          highlight StatusLine ctermbg=8 ctermfg=15
          highlight WildMenu ctermbg=11 ctermfg=0

          " Selected text in visual mode — muted bg keeps syntax colors readable
          highlight Visual ctermbg=8

          " Folded Color — muted surface
          highlight Folded ctermfg=15 ctermbg=8

          " 80-column marker — muted surface, no fg text underneath
          highlight ColorColumn ctermbg=8

          " Spelling Color
          highlight SpellBad term=reverse cterm=undercurl ctermbg=224 gui=undercurl guisp=#dc322f
          highlight SpellCap term=reverse cterm=undercurl ctermbg=81 gui=undercurl guisp=#268bd2
          highlight SpellLocal term=underline cterm=undercurl ctermbg=14 gui=undercurl guisp=#2aa198
          highlight SpellRare  term=reverse cterm=undercurl ctermbg=225 gui=undercurl guisp=#6c71c4

      endfunction

      " turn on/off syntax color
      function! ToggleHighlighColor()
          if exists("g:syntax_on")
              syntax off
          else
              syntax enable
              call HighlighColor()
          endif
      endfunction

      map <Leader>h :call ToggleHighlighColor()<CR>

      " }}}

      " Markdown preview {{{

      " Toggle in-buffer rendered markdown (render-markdown.nvim)
      map <leader>r :RenderMarkdown toggle<CR>

      " Live rendered preview in Firefox (markdown-preview.nvim)
      " Map to the Ex command, not <Plug>(MarkdownPreviewToggle): the nixpkgs
      " build ships the commands but not the <Plug> mappings.
      let g:mkdp_browser = 'firefox'
      nnoremap <leader>v :MarkdownPreviewToggle<CR>
      " }}}

      " Markdown Snippets {{{

      " to enable folding in markdown
      let g:markdown_folding = 0
      autocmd Filetype markdown map <Space><Space> <Esc>/<++><Enter>"_c4l

      autocmd Filetype markdown inoremap ,1 #<Space>
      autocmd Filetype markdown inoremap ,2 ##<Space>
      autocmd Filetype markdown inoremap ,3 ###<Space>
      autocmd Filetype markdown inoremap ,4 ####<Space>
      autocmd Filetype markdown inoremap ,5 #####<Space>
      autocmd Filetype markdown inoremap ,6 ######<Space>

      autocmd Filetype markdown inoremap ,s ~~~~<++><Esc>F~hi
      autocmd Filetype markdown inoremap ,b ****<++><Esc>F*hi
      autocmd Filetype markdown inoremap ,e **<++><Esc>F*i

      autocmd Filetype markdown inoremap ,h ---<Enter>

      autocmd Filetype markdown inoremap ,i ![](<++>)<++><Esc>F[a
      autocmd Filetype markdown inoremap ,l [](<++>)<++><Esc>F[a
      autocmd Filetype markdown inoremap ,c ```<Enter><Enter>```<++><Esc>ki

      autocmd Filetype markdown inoremap ,q ><Space>
      autocmd Filetype markdown inoremap ,t -<Space>[<Space>]<Space>

      autocmd Filetype markdown inoremap ,at !!!<space>info "Attendees:"
      autocmd Filetype markdown inoremap ,an !!!<space>note "Note:"
      autocmd Filetype markdown inoremap ,ac !!!<space>example "Action Items:"

      autocmd Filetype markdown inoremap ,sh ---<Enter>title: Title<++><Enter>subtitle: Subtitle<++><Enter>author: Author<++><enter>date: Date<++><Enter>theme: Boadilla<Enter>classoption: aspectratio=169<Enter>---<++><Esc>7k

      autocmd Filetype markdown inoremap ,wh # Things to get done on week <ESC>:read !date '+\%V'<CR>I<backspace><ESC>o
      autocmd Filetype markdown inoremap ,d <ESC>:read ! date '+\%A \%d \%B \%y'<CR>I<backspace><ESC>o
      autocmd Filetype markdown inoremap ,D <ESC>:read ! date '+\%A \%d \%B \%y \%H:\%M'<CR>I<backspace><ESC>o

      autocmd Filetype markdown inoremap ,gwr # Security Team Report Week <ESC>:read !date '+\%V'<CR>I<backspace><ESC>A, <ESC>:read !date '+\%Y'<CR>I<backspace><ESC>o<CR><CR>## Actions taken this week<CR><CR><++><CR><CR>## Actions planned for next week<CR><CR><++><CR><CR>## Progress of implementation of framework<CR><CR><++><CR><CR>## Security issues (high/medium) found this week<CR><CR><++><CR><CR>## Overview of actions + owners<CR><CR><++><ESC>18k^

      " Mark task as done
      map <leader>d ci[x<Esc>0
      " Mark task as special
      map <leader>o ci[o<Esc>0
      " Mark task as move forward
      map <leader>m 0f[dwdwi> <Esc>0

      " }}}

      " Save fold {{{
      augroup saveFolding
          autocmd!
          autocmd BufWinLeave note_index.md mkview
          autocmd BufWinEnter note_index.md silent loadview
      augroup END

      " }}}

      " Bash Snippets {{{
      autocmd Filetype sh map <Space><Space> <Esc>/<++><Enter>"_c4l

      autocmd Filetype sh inoremap \sh #!/usr/bin/env bash<CR>set -o nounset # Treat unset variables as an error
      autocmd Filetype sh inoremap \for for i in $ ;<CR>do<CR><++><CR>done<Esc><<3kf$a

      " To add banner like this
      " ================================================================================
      autocmd Filetype sh inoremap \ban <Esc>80i=<Esc>A<Enter><Enter><Esc>80i=<Esc>k^i<space>

      " }}}

      " show line numbers {{{
      augroup numbertoggle
        autocmd!
        autocmd BufEnter,FocusGained,InsertLeave * set relativenumber
        autocmd BufLeave,FocusLost,InsertEnter   * set norelativenumber
      augroup END

      " }}}

      " Openbrowser Setting {{{
      let g:netrw_nogx = 1 " disable netrw's gx mapping
      nmap gx <Plug>(openbrowser-smart-search)
      vmap gx <Plug>(openbrowser-smart-search)

      " }}}

      " HTML Snippets {{{

      autocmd Filetype html map <Space><Space> <Esc>/<++><Enter>"_c4l
      autocmd Filetype html inoremap ,html <html><CR><head><CR><title><++></title><CR></head><CR><body><CR></body><CR></html><ESC>6k^
      autocmd Filetype html inoremap ,script <script src="<++>"></script><Esc>^

      " }}}

      " Enable Python syntax highlighting
      let python_highlight_all = 1
    '';
  };
}
