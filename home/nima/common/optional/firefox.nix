{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:

let
  # rycee's NUR addon set, scoped to this system's architecture.
  addons = inputs.firefox-addons.packages.${pkgs.stdenv.hostPlatform.system};

  # Semantic UI colours from the active system theme (see
  # home/nima/common/core/theme.nix); interpolated into the chrome CSS below so
  # the browser follows my.activeTheme like the terminal, sway and notifications.
  ui = config.my.ui;

  # Bundled (app-provided) search engines to hide. eBay ships region-specific
  # ids (ebay-de, ebay-nl, …) and only the active one matters, so hide them
  # all — hiding an inactive id is a harmless no-op.
  hiddenSearchEngineIds =
    [
      "google"
      "bing"
      "amazondotcom-us"
      "ddg"
      "wikipedia"
      "perplexity"
    ]
    ++ map (r: "ebay${r}") [
      ""
      "-at"
      "-au"
      "-be"
      "-ca"
      "-ch"
      "-de"
      "-es"
      "-fr"
      "-ie"
      "-it"
      "-nl"
      "-pl"
      "-uk"
    ];
in
{
  # ===========================================================================
  # Firefox (shared) — minimal UI, native vertical tabs
  # ===========================================================================
  # Installs Firefox and manages its profile (and extensions) declaratively.
  # The toolbar layout in `browser.uiCustomization.state` keys off each
  # extension's intrinsic addon ID (e.g. Bitwarden's
  # `{446900e4-71c2-419f-a6a7-df9c091e268b}`), which is identical whether the
  # extension is installed by hand or via Nix — so Nix-managing addons does
  # NOT change the widget IDs and the placement stays valid.

  programs.firefox = {
    enable = true;

    # On Darwin, don't let Nix install Firefox — Homebrew provides the .app
    # (see hosts/mac/default.nix) and `pkgs.firefox` would be a slow from-source
    # build (firefox-bin is Linux-only). `package = null` makes Home Manager
    # manage only the profile (settings, search, extensions, userChrome/Content),
    # which it writes to ~/Library/Application Support/Firefox on macOS.
    package = if pkgs.stdenv.isDarwin then null else pkgs.firefox;

    # Let the Bitwarden browser extension talk to the bitwarden-desktop app
    # (browser unlock / autofill via the native messaging bridge). Skipped on
    # Darwin: the manifest is only wired through a Nix-wrapped Firefox, and the
    # Homebrew Bitwarden app registers its own native-messaging bridge there.
    nativeMessagingHosts = lib.optionals (!pkgs.stdenv.isDarwin) [ pkgs.bitwarden-desktop ];

    # Allow every managed extension to run in private windows (the "Run in
    # Private Windows" checkbox, normally a per-addon manual approval). Only
    # reachable via enterprise policy (`private_browsing`, Firefox 136+ — same
    # floor as the vertical tabs above). On Linux this lands in the wrapped
    # package's policies.json; on Darwin Home Manager writes it to the
    # org.mozilla.firefox user defaults (with EnterprisePoliciesEnabled), which
    # the Homebrew Firefox.app picks up. Side effect: about:preferences shows a
    # "your browser is being managed" notice.
    # Don't let Firefox auto-update the Nix-managed extensions. An in-session
    # auto-update replaces the store symlink with a real xpi; the next
    # home-manager switch swaps the old version back in while Firefox keeps
    # the updated one in memory, and lazily-loaded extension resources (e.g.
    # Bitwarden's fido2 page script, i.e. passkeys) break until restart.
    # Extension versions now move only with the firefox-addons flake input.
    policies.ExtensionUpdate = false;

    policies.ExtensionSettings = {
      "{446900e4-71c2-419f-a6a7-df9c091e268b}".private_browsing = true; # Bitwarden
      "{d7742d87-e61d-4b78-b8a1-b469842139fa}".private_browsing = true; # Vimium
      "uBlock0@raymondhill.net".private_browsing = true; # uBlock Origin
      "jid1-MnnxcxisBPnSXQ@jetpack".private_browsing = true; # Privacy Badger
    };

    # Web Serial (Firefox 151+) is blocked outright as soon as any enterprise
    # policy is set — and the two above are. 3 = allowed: sites may ask, and
    # the normal per-port permission prompt still applies. Needed for ZMK
    # Studio (https://zmk.studio) to reach the keyboard over USB.
    policies.DefaultSerialGuardSetting = 3;

    profiles.default = {
      isDefault = true;

      # --- Extensions (declarative) --------------------------------------
      # `force` is required once `extensions.settings` is used, and makes
      # Home Manager the sole owner of this profile's extension set (add-ons
      # installed by hand will be removed on the next switch).
      extensions = {
        force = true;
        packages = [
          addons.bitwarden
          addons.vimium
          addons.ublock-origin
          addons.privacy-badger
        ];

        # Pin each add-on's state so there's no "enable this add-on?" prompt.
        settings."{446900e4-71c2-419f-a6a7-df9c091e268b}".force = true; # Bitwarden
        settings."{d7742d87-e61d-4b78-b8a1-b469842139fa}".force = true; # Vimium
        settings."uBlock0@raymondhill.net".force = true; # uBlock Origin
        settings."jid1-MnnxcxisBPnSXQ@jetpack".force = true; # Privacy Badger
      };

      settings = {
        # --- Native vertical tabs (Firefox 136+) -------------------------
        "sidebar.revamp" = true;
        "sidebar.verticalTabs" = true;
        # Keep the vertical tab strip visible. Firefox 154 changed
        # "hide-sidebar" semantics: it now force-hides the launcher (tab strip
        # included) on every startup/new window, overriding the persisted
        # visible state. Expand-on-hover moved to its own boolean
        # (sidebar.expandOnHover), so this pref is just shown vs. hidden now.
        "sidebar.visibility" = "always-show";
        # Remove the sidebar tool icons (history, bookmarks, synced tabs,
        # AI chat) that the revamped vertical-tabs sidebar shows. NOTE: on a
        # fresh profile this pref is not enough — Firefox's one-time sidebar
        # migration writes the default tools *after* user.js is applied, so
        # the icons show until the sidebar settings panel is opened once.
        # The userChrome.css rule below hides them deterministically instead.
        "sidebar.main.tools" = "";

        # --- Allow userChrome.css to take effect -------------------------
        "toolkit.legacyUserProfileCustomizations.stylesheets" = true;

        # --- Auto-enable Nix-installed extensions ------------------------
        # Firefox defaults this to 15 (all scopes), which silently DISABLES
        # every profile-/side-loaded add-on until approved by hand. 0 turns
        # that off so the extensions managed above come up enabled.
        "extensions.autoDisableScopes" = 0;

        # --- Disable the built-in password manager (Bitwarden is used) ---
        "signon.rememberSignons" = false; # no save-password prompts / store
        "signon.autofillForms" = false; # don't autofill saved logins
        "signon.generation.enabled" = false; # no "suggest strong password"
        "signon.management.page.breach-alerts.enabled" = false;

        # --- Quality-of-life ---------------------------------------------
        # Never show the bookmarks toolbar (also accepts "always"/"newtab").
        "browser.toolbars.bookmarks.visibility" = "never";
        "browser.aboutConfig.showWarning" = false;
        "datareporting.healthreport.uploadEnabled" = false;
        "browser.newtabpage.activity-stream.feeds.section.topstories" = false;
        "browser.startup.homepage" = "about:home";
        "browser.newtabpage.enabled" = true;
        "browser.newtabpage.activity-stream.newtabWallpapers.enabled" = true;
        "browser.newtabpage.activity-stream.newtabWallpapers.user.enabled" = true;
        "browser.newtabpage.activity-stream.newtabWallpapers.customColor.enabled" = true;
        "browser.newtabpage.activity-stream.newtabWallpapers.wallpaper" = "solid-color-picker-${ui.surface}";

        # --- Telemetry / data collection ---------------------------------
        "toolkit.telemetry.enabled" = false;
        "toolkit.telemetry.unified" = false;
        "toolkit.telemetry.archive.enabled" = false;
        "app.shield.optoutstudies.enabled" = false; # no Shield studies
        "datareporting.policy.dataSubmissionEnabled" = false;
        "browser.discovery.enabled" = false; # no "recommended extensions"

        # --- New-tab clutter (Pocket itself is gone as of FF 151) --------
        "browser.newtabpage.activity-stream.showSponsored" = false;
        "browser.newtabpage.activity-stream.showSponsoredTopSites" = false;
        "browser.newtabpage.activity-stream.feeds.topsites" = false;
        "browser.newtabpage.activity-stream.feeds.section.highlights" = false;
        "browser.newtabpage.activity-stream.showSearch" = false;
        "browser.newtabpage.activity-stream.showWeather" = false;
        "browser.newtabpage.activity-stream.system.showWeather" = false;
        "browser.newtabpage.activity-stream.widgets.system.enabled" = false;
        "browser.newtabpage.activity-stream.logowordmark.alwaysVisible" = false;

        # --- Form autofill (Bitwarden handles logins; kill the rest) -----
        "extensions.formautofill.addresses.enabled" = false;
        "extensions.formautofill.creditCards.enabled" = false;

        # --- Security ----------------------------------------------------
        "dom.security.https_only_mode" = true; # HTTPS-only mode
        "network.trr.mode" = 2; # DNS-over-HTTPS (opportunistic)
        # Use system DNS for split DNS at home and over UniFi Teleport.
        "network.trr.excluded-domains" = "nmsd.xyz";
        "browser.contentblocking.category" = "strict"; # strict tracking protection

        # --- UX ----------------------------------------------------------
        "browser.uidensity" = 1; # compact toolbar (pairs well with vertical tabs)
        "browser.download.useDownloadDir" = false; # always ask where to save
        "browser.tabs.closeWindowWithLastTab" = false;
        "browser.aboutwelcome.enabled" = false; # no onboarding tour
        "browser.urlbar.suggest.searches" = false; # no search-engine suggestions

        # --- Base theme (follows the active theme's polarity) ------------
        # Makes the surfaces userChrome.css doesn't reach (context menus, the
        # urlbar dropdown, popups) render in the right light/dark variant so
        # they don't clash with the themed chrome.
        "extensions.activeThemeID" =
          if config.my.polarity == "light" then
            "firefox-compact-light@mozilla.org"
          else
            "firefox-compact-dark@mozilla.org";

        # --- Misc cleanup ------------------------------------------------
        "browser.shell.checkDefaultBrowser" = false; # no "make default" nag
        # Firefox Suggest / sponsored urlbar results off.
        "browser.urlbar.quicksuggest.enabled" = false;
        "browser.urlbar.suggest.quicksuggest.sponsored" = false;
        "browser.urlbar.suggest.quicksuggest.nonsponsored" = false;
        # Remaining telemetry / recommendation channels.
        "app.normandy.enabled" = false;
        "extensions.htmlaboutaddons.recommendations.enabled" = false;
        "extensions.getAddons.showPane" = false;

        # --- Toolbar / UI layout -----------------------------------------
        # Deterministic layout: all four extension buttons live in `nav-bar`
        # so they're pinned to the toolbar (Bitwarden included), and
        # `unified-extensions-area` (the puzzle-menu overflow) is left empty.
        # Widget IDs derive from each add-on's intrinsic ID, so they're stable
        # across machines. Double quotes are literal in this Nix indented
        # string and the JSON contains no `${`.
        "browser.uiCustomization.state" = ''{"placements":{"widget-overflow-fixed-list":[],"unified-extensions-area":[],"nav-bar":["back-button","forward-button","urlbar-container","unified-extensions-button","downloads-button","_446900e4-71c2-419f-a6a7-df9c091e268b_-browser-action","_d7742d87-e61d-4b78-b8a1-b469842139fa_-browser-action","jid1-mnnxcxisbpnsxq_jetpack-browser-action","ublock0_raymondhill_net-browser-action","vertical-spacer"],"toolbar-menubar":["menubar-items"],"TabsToolbar":[],"vertical-tabs":["tabbrowser-tabs"],"PersonalToolbar":["personal-bookmarks"]},"seen":["developer-button","screenshot-button","_446900e4-71c2-419f-a6a7-df9c091e268b_-browser-action","reset-pbm-toolbar-button","ipprotection-button","_d7742d87-e61d-4b78-b8a1-b469842139fa_-browser-action","jid1-mnnxcxisbpnsxq_jetpack-browser-action","ublock0_raymondhill_net-browser-action"],"dirtyAreaCache":["nav-bar","vertical-tabs","TabsToolbar","PersonalToolbar","unified-extensions-area"],"currentVersion":24,"newElementCount":9}'';
      };

      # --- Declarative search engines ------------------------------------
      # European, privacy-leaning engines (from european-alternatives.eu).
      # `force` is required to overwrite Firefox's existing search.json store.
      # GOOD (good.de) is omitted: its query-URL format isn't reliably
      # documented and a wrong template would just break that engine.
      search = {
        force = true;
        default = "ecosia";
        privateDefault = "ecosia";
        order = [
          "ecosia"
          "qwant"
          "mojeek"
          "swisscows"
          "metager"
        ];
        engines = {
          # Keyed by engine id (HM 25.11 requires ids, not display names).
          "ecosia" = {
            urls = [ { template = "https://www.ecosia.org/search?q={searchTerms}"; } ];
            definedAliases = [ "@ec" ];
          };
          "qwant" = {
            urls = [ { template = "https://www.qwant.com/?q={searchTerms}"; } ];
            definedAliases = [ "@qw" ];
          };
          "mojeek" = {
            name = "Mojeek";
            urls = [ { template = "https://www.mojeek.com/search?q={searchTerms}"; } ];
            definedAliases = [ "@mj" ];
          };
          "swisscows" = {
            name = "swisscows";
            urls = [ { template = "https://swisscows.com/en/web?query={searchTerms}"; } ];
            definedAliases = [ "@sc" ];
          };
          "metager" = {
            name = "metaGer";
            urls = [ { template = "https://metager.org/meta/meta.ger3?eingabe={searchTerms}"; } ];
            definedAliases = [ "@mg" ];
          };
        }
        # Hide the bundled engines (keyed by their search-config-v2 ids).
        // lib.genAttrs hiddenSearchEngineIds (_: { metaData.hidden = true; });
      };

      # userChrome.css — hide the nav-bar widgets Firefox force-re-adds even
      # when removed from uiCustomization.state. Keyboard-only workflow, so
      # back/forward and the extensions (puzzle) button are all dead weight;
      # only the address bar stays visible.
      userChrome = ''
        #back-button,
        #forward-button,
        #unified-extensions-button {
          display: none !important;
        }

        /* Hide the built-in sidebar tool icons (history, bookmarks, synced
           tabs, AI chat). Deterministic backstop for `sidebar.main.tools`,
           which Firefox's first-run migration overrides on a fresh profile.
           Extension sidebar buttons and the customize gear are left intact.
           Matched by tag: Firefox 154 renamed the wrapper id #sidebar-main to
           #sidebar-container, but the <sidebar-main> element is stable. */
        sidebar-main moz-button[view="viewHistorySidebar"],
        sidebar-main moz-button[view="viewBookmarksSidebar"],
        sidebar-main moz-button[view="viewSyncedTabsSidebar"],
        sidebar-main moz-button[view="viewGenaiChatSidebar"] {
          display: none !important;
        }

        :root {
          --sidebar-launcher-button-padding-inline: 8px !important;
        }

        /* ===== System theme (browser chrome) ======================= */
        /* Values interpolated from config.my.ui (Nix) — they follow whichever
           theme my.activeTheme selects. Variable names kept for brevity. */
        :root {
          --nb-deep-blue: ${ui.surface};    /* primary chrome background      */
          --nb-surface:   ${ui.surfaceAlt}; /* lifted surface (fields / tabs) */
          --nb-lime:      ${ui.accent};     /* primary accent (active state)  */
          --nb-violet:    ${ui.indicator};  /* secondary accent               */
          --nb-lavender:  ${ui.muted};      /* soft accent (hover)            */
          --nb-light-blue: ${ui.onSurface}; /* foreground text / icons        */
          --nb-on-accent: ${ui.onAccent};   /* legible text on accent fills   */

          /* Theme variables consumed by toolbars, fields and sidebar. */
          --lwt-accent-color: var(--nb-deep-blue) !important;
          --toolbar-bgcolor: var(--nb-deep-blue) !important;
          --toolbar-color: var(--nb-light-blue) !important;
          --lwt-text-color: var(--nb-light-blue) !important;
          --toolbarbutton-icon-fill: var(--nb-light-blue) !important;
          --toolbarbutton-icon-fill-attention: var(--nb-lime) !important;

          --toolbar-field-background-color: var(--nb-surface) !important;
          --toolbar-field-color: var(--nb-light-blue) !important;
          --toolbar-field-focus-background-color: var(--nb-surface) !important;
          --toolbar-field-focus-color: var(--nb-light-blue) !important;
          --toolbar-field-focus-border-color: var(--nb-lime) !important;

          /* Text-selection highlight inside the address/search bar. */
          --lwt-toolbar-field-highlight: var(--nb-lime) !important;
          --lwt-toolbar-field-highlight-text: var(--nb-on-accent) !important;

          --sidebar-background-color: var(--nb-deep-blue) !important;
          --sidebar-text-color: var(--nb-light-blue) !important;

          --tab-selected-bgcolor: var(--nb-surface) !important;
          --tab-selected-textcolor: var(--nb-light-blue) !important;
        }

        /* Paint the main chrome surfaces directly (robust regardless of
           the active built-in theme). */
        #navigator-toolbox,
        #nav-bar,
        #TabsToolbar,
        #PersonalToolbar,
        #sidebar-container,
        sidebar-main,
        #tabbrowser-tabbox {
          background-color: var(--nb-deep-blue) !important;
          color: var(--nb-light-blue) !important;
        }

        /* Color the content viewport itself so there's no black flash before
           a page (or the new-tab page) paints. */
        #tabbrowser-tabpanels,
        .browserStack,
        browser[type="content"] {
          background-color: var(--nb-deep-blue) !important;
        }

        /* Active tab: lifted surface with a lime accent bar. */
        .tabbrowser-tab[visuallyselected="true"] .tab-background {
          background-color: var(--nb-surface) !important;
          box-shadow: inset 3px 0 0 0 var(--nb-lime) !important;
        }

        /* Tab hover: soft lavender wash. */
        .tabbrowser-tab:hover:not([visuallyselected="true"]) .tab-background {
          background-color: color-mix(in srgb, var(--nb-lavender) 12%, transparent) !important;
        }

        /* Lime text-selection in the address/search bar (fallback for the
           --lwt-toolbar-field-highlight* variables above). */
        #urlbar-input::selection,
        #urlbar .urlbar-input::selection,
        #searchbar .searchbar-textbox::selection {
          background-color: var(--nb-lime) !important;
          color: var(--nb-on-accent) !important;
        }
      '';

      # userContent.css — styles web *content* pages (the chrome is handled
      # by userChrome.css above). Recolors the New Tab / Home page, which is
      # Firefox content (not chrome) and so unreachable from userChrome.
      userContent = ''
        /* New Tab / Home page: paint it Deep Blue and hide every content
           element (search box, shortcuts, sections, personalize button) so
           it looks blank but matches the theme. Coloring <html> guarantees
           the whole viewport is filled even after the content is hidden. */
        @-moz-document url("about:home"), url("about:newtab") {
          html,
          body {
            background-color: ${ui.surface} !important;
            color: ${ui.onSurface} !important;
          }
          main,
          .personalize-button,
          .customize-menu {
            display: none !important;
          }
        }
      '';
    };
  };
}
