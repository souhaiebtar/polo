/*
 * FolderSyncWindow.vala
 *
 * Copyright 2026 souhaiebtar <tarhounisouhaieb@gmail.com>
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston,
 * MA 02110-1301, USA.
 *
 *
 */

using Gtk;
using Gee;

using TeeJee.Logging;
using TeeJee.FileSystem;
using TeeJee.JsonHelper;
using TeeJee.ProcessHelper;
using TeeJee.GtkHelper;
using TeeJee.System;
using TeeJee.Misc;

/* Folder synchronize (Krusader/Dolphin style).
 *
 * Compares two folders with `rsync --dry-run --itemize-changes` and lists
 * what would happen when copying one into the other, in both directions:
 * files only in the source (to copy), files that differ (to update), and
 * files only in the destination (to delete when mirroring). The user picks
 * the direction and whether to mirror (delete extras), then runs the sync
 * with progress through a background script. */

public class FolderSyncWindow : Gtk.Window {

	private FileViewPane pane;

	private Gtk.Entry txt_left;
	private Gtk.Entry txt_right;
	private Gtk.ComboBoxText cmb_direction;
	private Gtk.CheckButton chk_delete;
	private Gtk.CheckButton chk_dry_run;
	private Gtk.TreeView treeview;
	private Gtk.ListStore store;
	private Gtk.Label lbl_status;
	private Gtk.Button btn_sync;

	// direction values: "l2r" left -> right, "r2l" right -> left
	private const string DIR_L2R = "l2r";
	private const string DIR_R2L = "r2l";

	public FolderSyncWindow(FileViewPane parent_pane){

		pane = parent_pane;

		set_transient_for(App.main_window);
		set_modal(true);
		window_position = WindowPosition.CENTER_ON_PARENT;
		resizable = true;
		deletable = true;
		icon = get_app_icon(16);
		title = _("Synchronize Folders");

		string left = "";
		string right = "";

		if ((pane.view.current_item != null) && pane.view.current_item.is_local && !pane.view.current_item.is_trash){
			left = pane.view.current_item.file_path;
		}
		if ((pane.panel.opposite_pane != null) && (pane.panel.opposite_pane.view.current_item != null)
			&& pane.panel.opposite_pane.view.current_item.is_local){
			right = pane.panel.opposite_pane.view.current_item.file_path;
		}

		init_ui(left, right);

		show_all();

		if ((left.length > 0) && (right.length > 0)){
			compare();
		}
	}

	private void init_ui(string left, string right){

		set_default_size(820, 560);

		var vbox_main = new Gtk.Box(Orientation.VERTICAL, 8);
		vbox_main.margin = 10;
		add(vbox_main);

		// folders
		var grid = new Gtk.Grid();
		grid.row_spacing = 6;
		grid.column_spacing = 8;
		vbox_main.add(grid);

		var lbl = new Gtk.Label(_("Left folder"));
		lbl.xalign = 0.0f;
		grid.attach(lbl, 0, 0, 1, 1);

		txt_left = new Gtk.Entry();
		txt_left.hexpand = true;
		txt_left.text = left;
		grid.attach(txt_left, 1, 0, 1, 1);

		lbl = new Gtk.Label(_("Right folder"));
		lbl.xalign = 0.0f;
		grid.attach(lbl, 0, 1, 1, 1);

		txt_right = new Gtk.Entry();
		txt_right.hexpand = true;
		txt_right.text = right;
		grid.attach(txt_right, 1, 1, 1, 1);

		// options
		var hbox = new Gtk.Box(Orientation.HORIZONTAL, 6);
		vbox_main.add(hbox);

		hbox.add(new Gtk.Label(_("Direction")));

		cmb_direction = new Gtk.ComboBoxText();
		cmb_direction.append_text(_("Left to Right"));
		cmb_direction.append_text(_("Right to Left"));
		cmb_direction.active = 0;
		hbox.add(cmb_direction);

		chk_delete = new Gtk.CheckButton.with_label(_("Mirror (delete extra files in destination)"));
		hbox.add(chk_delete);

		chk_dry_run = new Gtk.CheckButton.with_label(_("Dry run"));
		chk_dry_run.active = false;
		hbox.add(chk_dry_run);

		// buttons
		hbox = new Gtk.Box(Orientation.HORIZONTAL, 6);
		vbox_main.add(hbox);

		var btn_compare = new Gtk.Button.with_label(_("Compare"));
		btn_compare.image = IconManager.lookup_image("view-refresh", 16);
		btn_compare.always_show_image = true;
		hbox.add(btn_compare);
		btn_compare.clicked.connect(() => { compare(); });

		btn_sync = new Gtk.Button.with_label(_("Synchronize"));
		btn_sync.image = IconManager.lookup_image("go-next", 16);
		btn_sync.always_show_image = true;
		hbox.add(btn_sync);
		btn_sync.clicked.connect(() => { run_sync(); });

		var btn_close = new Gtk.Button.with_label(_("Close"));
		hbox.add(btn_close);
		btn_close.clicked.connect(() => { destroy(); });

		lbl_status = new Gtk.Label("");
		lbl_status.xalign = 0.0f;
		hbox.add(lbl_status);
		lbl_status.hexpand = true;
		lbl_status.ellipsize = Pango.EllipsizeMode.START;

		// differences list
		var scrolled = new Gtk.ScrolledWindow(null, null);
		scrolled.set_shadow_type(ShadowType.ETCHED_IN);
		scrolled.hscrollbar_policy = PolicyType.AUTOMATIC;
		scrolled.vscrollbar_policy = PolicyType.AUTOMATIC;
		scrolled.hexpand = true;
		scrolled.vexpand = true;
		vbox_main.add(scrolled);

		treeview = new Gtk.TreeView();
		treeview.get_selection().mode = Gtk.SelectionMode.NONE;
		scrolled.add(treeview);

		add_column(_("Action"), 0, 90);
		add_column(_("File"), 1, -1);

		store = new Gtk.ListStore(2, typeof(string), typeof(string));
		treeview.set_model(store);
	}

	private void add_column(string title, int index, int width){
		var col = new Gtk.TreeViewColumn();
		col.title = title;
		if (width > 0){ col.min_width = width; col.fixed_width = width; }
		else { col.expand = true; }
		treeview.append_column(col);

		var cell = new Gtk.CellRendererText();
		cell.ellipsize = Pango.EllipsizeMode.END;
		col.pack_start(cell, true);
		col.set_cell_data_func(cell, (cell_layout, c, model, iter) => {
			string text;
			model.get(iter, index, out text, -1);
			((Gtk.CellRendererText) c).text = text;
		});
	}

	private bool compare(){

		string left = txt_left.text.strip();
		string right = txt_right.text.strip();

		store.clear();

		if (!dir_exists(left) || !dir_exists(right)){
			lbl_status.label = _("Folder not found");
			return false;
		}

		if ((left == right) || left.has_prefix(right + "/") || right.has_prefix(left + "/")){
			lbl_status.label = _("Folders must be different and not nested");
			return false;
		}

		string[] argv = { "rsync", "--dry-run", "--itemize-changes", "--recursive", "--exclude=.polo-sync.tmp" };
		var args = new Gee.ArrayList<string>();
		foreach (var a in argv){ args.add(a); }
		if (chk_delete.active){ args.add("--delete"); }
		args.add(left + "/");
		args.add(right + "/");

		string std_out = "";
		string std_err = "";
		int status = -1;

		var arg_array = new string[args.size + 1];
		for (int i = 0; i < args.size; i++){ arg_array[i] = args[i]; }

		try {
			Process.spawn_sync(null, arg_array, null, SpawnFlags.SEARCH_PATH, null, out std_out, out std_err, out status);
		}
		catch (Error e){
			lbl_status.label = e.message;
			return false;
		}

		if (status != 0){
			lbl_status.label = _("rsync failed") + (std_err != null ? ": " + std_err.strip() : "");
			return false;
		}

		int count = 0;

		foreach (var line in std_out.split("\n")){
			if (line.strip().length == 0){ continue; }

			string code = line.substring(0, 11).strip();
			string path = line.substring(11, line.length - 11).strip();

			string action = describe_action(code);

			TreeIter iter;
			store.append(out iter);
			store.set(iter, 0, action, -1);
			store.set(iter, 1, path, -1);
			count++;
		}

		lbl_status.label = (count == 0) ? _("Folders are identical") : _("%d difference(s)").printf(count);
		return true;
	}

	private string describe_action(string code){
		if (code.has_prefix(">f")){ return _("Copy"); }
		if (code.has_prefix("cd")){ return _("Directory"); }
		if (code.has_prefix("*deleting")){ return _("Delete"); }
		if (code.contains("deleting")){ return _("Delete"); }
		if (code.has_prefix("cL")){ return _("Link"); }
		return code;
	}

	private void run_sync(){

		string left = txt_left.text.strip();
		string right = txt_right.text.strip();

		if (!dir_exists(left) || !dir_exists(right)){
			gtk_messagebox(_("Synchronize"), _("Folder not found"), this, true);
			return;
		}

		bool reverse = (cmb_direction.active == 1);
		string src = reverse ? right : left;
		string dst = reverse ? left : right;

		string cmd = "rsync --recursive --times --itemize-changes";
		if (chk_delete.active){ cmd += " --delete"; }
		if (chk_dry_run.active){ cmd += " --dry-run"; }
		cmd += " '%s/' '%s/'".printf(escape_single_quote(src), escape_single_quote(dst));

		log_debug("folder sync: %s".printf(cmd));

		string script = "#!/bin/bash\n%s\n".printf(cmd);

		exec_script_async(script);

		// show the command in the status line
		lbl_status.label = (chk_dry_run.active ? _("Dry run started") : _("Sync started"));
	}
}
