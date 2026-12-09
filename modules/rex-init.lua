-- Rex keybindings, mirroring the tmux config in modules/shell.nix.
-- Prefix is ctrl+b, as in tmux. "ctrl+b>x" means press ctrl+b, then x.

-- Pane splitting (tmux: bind | / bind -)
rex.bind("ctrl+b>shift+\\", "pane.split", { direction = "right" })
rex.bind("ctrl+b>-", "pane.split", { direction = "down" })

-- Tabs (tmux windows). Only client.tab.new is confirmed so far.
rex.bind("ctrl+b>c", "client.tab.new")
-- rex.bind("ctrl+b>p", "client.tab.previous")  -- name unverified
-- rex.bind("ctrl+b>n", "client.tab.next")      -- name unverified

-- Zoom / close (names unverified; remove if flagged)
rex.bind("ctrl+b>z", "pane.zoom")
rex.bind("ctrl+b>x", "pane.close")

-- Alt-arrow pane switching (name unverified; remove if flagged)
rex.bind("alt+left", "pane.focus", { direction = "left" })
rex.bind("alt+right", "pane.focus", { direction = "right" })
rex.bind("alt+up", "pane.focus", { direction = "up" })
rex.bind("alt+down", "pane.focus", { direction = "down" })
