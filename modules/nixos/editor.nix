{ inputs, ... }: {
  imports = [ inputs.nvf.nixosModules.default ];

  programs.nvf = {
    enable = true;
    settings.vim = {
      viAlias = true;
      vimAlias = true;
      lineNumberMode = "number";

      options = {
        mouse = "a";
        tabstop = 2;
        shiftwidth = 2;
        expandtab = true;
      };

      clipboard = {
        enable = true;
        registers = "unnamedplus";
      };

      theme = {
        enable = true;
        name = "catppuccin";
        style = "mocha";
      };

      # --- Orientace ---------------------------------------------------------
      binds.whichKey.enable = true;        # po stisku mezerníku menu všech zkratek
      binds.cheatsheet.enable = true;      # :Cheatsheet
      telescope.enable = true;             # <Space>ff soubory, <Space>fg hledání textu
      filetree.neo-tree.enable = true;     # strom souborů (Ctrl+N)
      tabline.nvimBufferline.enable = true;  # otevřené soubory jako záložky nahoře
      statusline.lualine.enable = true;
      git.enable = true;                   # změny vůči gitu u čísel řádků
      autopairs.nvim-autopairs.enable = true;
      comments.comment-nvim.enable = true; # gcc = (od)komentovat řádek

      # --- LSP: errory, doplňování, formátování -------------------------------
      autocomplete.blink-cmp.enable = true;
      lsp = {
        enable = true;
        formatOnSave = true;
      };

      languages = {
        enableTreesitter = true;
        enableFormat = true;
        enableExtraDiagnostics = true;     # statix + deadnix

        nix = {
          enable = true;
          lsp.servers = [ "nil" ];         # později: [ "nixd" ]
          format.type = [ "alejandra" ];   # stejný formátovač jako ve VS Code na Macu
        };
        bash.enable = true;
        json.enable = true;
        yaml.enable = true;
        markdown.enable = true;
      };

      # --- Zkratky jako v běžném editoru --------------------------------------
      keymaps = [
        {
          key = "<C-s>";
          mode = [ "n" "i" "v" ];
          action = "<cmd>w<cr><esc>";
          desc = "Uložit soubor";
        }
        {
          key = "<C-n>";
          mode = [ "n" ];
          action = "<cmd>Neotree toggle<cr>";
          desc = "Strom souborů";
        }
        {
          key = "<C-q>";
          mode = [ "n" ];
          action = "<cmd>confirm qa<cr>";
          desc = "Zavřít editor (zeptá se na neuložené)";
        }
      ];
    };
  };
}
