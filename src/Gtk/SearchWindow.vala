/*
 * SearchWindow.vala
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

/* Search dialog: find files under a folder by name (plain, *? glob or /regex/)
 * and optionally by content. Results open in the file view as a virtual
 * folder; the search can be saved under a name for later use (saved searches
 * are listed in the Tools menu and open the same way). */

public class SearchWindow : Gtk.Dialog {

	private FileViewPane pane;

	private Gtk.Entry txt_pattern;
	private Gtk.CheckButton chk_content;
	private Gtk.ComboBoxText cmb_root;
	private Gtk.Entry txt_root;
	private Gtk.Entry txt_save_name;

	private string current_path = "";

	public SearchWindow(FileViewPane parent_pane){

		pane = parent_pane;

		set_transient_for(App.main_window);
		set_modal(true);
		window_position = WindowPosition.CENTER_ON_PARENT;
		resizable = false;
		deletable = true;
		icon = get_app_icon(16);
		title = _("Search");

		if ((pane.view.current_item != null) && pane.view.current_item.is_local && !pane.view.current_item.is_trash){
			current_path = pane.view.current_item.file_path;
		}

		init_ui();
		show_all();
	}

	private void init_ui(){

		set_default_size(560, -1);

		var vbox = get_content_area() as Gtk.Box;
		vbox.margin = 12;
		vbox.spacing = 8;

		// pattern
		var hbox = new Gtk.Box(Orientation.HORIZONTAL, 6);
		vbox.add(hbox);

		var label = new Gtk.Label(_("Pattern"));
		label.xalign = 0.0f;
		hbox.add(label);

		txt_pattern = new Gtk.Entry();
		txt_pattern.hexpand = true;
		txt_pattern.placeholder_text = _("Name, * ? wildcards or /regex/");
		hbox.add(txt_pattern);

		chk_content = new Gtk.CheckButton.with_label(_("Search contents"));
		chk_content.set_tooltip_text(_("Also match the text inside files (first 1 MB, text files only)"));
		vbox.add(chk_content);

		// root
		hbox = new Gtk.Box(Orientation.HORIZONTAL, 6);
		vbox.add(hbox);

		label = new Gtk.Label(_("Location"));
		label.xalign = 0.0f;
		hbox.add(label);

		cmb_root = new Gtk.ComboBoxText();
		cmb_root.append_text(_("Current folder"));
		cmb_root.append_text(_("Home"));
		cmb_root.append_text(_("Filesystem"));
		cmb_root.append_text(_("Other..."));
		cmb_root.active = 0;
		hbox.add(cmb_root);

		txt_root = new Gtk.Entry();
		txt_root.hexpand = true;
		txt_root.text = current_path;
		txt_root.sensitive = false;
		hbox.add(txt_root);

		cmb_root.changed.connect(() => {
			switch (cmb_root.active){
			case 0: txt_root.text = current_path; txt_root.sensitive = false; break;
			case 1: txt_root.text = App.user_home; txt_root.sensitive = false; break;
			case 2: txt_root.text = "/"; txt_root.sensitive = false; break;
			default: txt_root.sensitive = true; break;
			}
		});

		// save
		hbox = new Gtk.Box(Orientation.HORIZONTAL, 6);
		vbox.add(hbox);

		label = new Gtk.Label(_("Save search as"));
		label.xalign = 0.0f;
		hbox.add(label);

		txt_save_name = new Gtk.Entry();
		txt_save_name.hexpand = true;
		txt_save_name.placeholder_text = _("Leave empty to search once");
		hbox.add(txt_save_name);

		var btn_save = new Gtk.Button.with_label(_("Save & Search"));
		btn_save.set_tooltip_text(_("Save this search in the Saved Searches menu and run it"));
		hbox.add(btn_save);
		btn_save.clicked.connect(()=>{
			run_search(true);
		});

		// buttons
		add_button(_("Cancel"), Gtk.ResponseType.CANCEL);

		var btn_ok = (Gtk.Button) add_button(_("Search"), Gtk.ResponseType.OK);
		btn_ok.clicked.connect(()=>{
			run_search(false);
		});

		txt_pattern.activate.connect(()=>{
			run_search(false);
		});
	}

	private string selected_root(){
		string r = txt_root.text.strip();
		if (r.length == 0){ r = current_path; }
		return r;
	}

	private void run_search(bool save){

		string pattern = txt_pattern.text;
		string root = selected_root();

		if (pattern.length == 0){
			gtk_messagebox(_("Search"), _("Enter a pattern"), this, true);
			return;
		}

		if (!dir_exists(root)){
			gtk_messagebox(_("Search"), _("Folder not found") + ": " + root, this, true);
			return;
		}

		bool content = chk_content.active;

		if (save){
			string name = txt_save_name.text.strip();
			if (name.length == 0){
				gtk_messagebox(_("Search"), _("Enter a name for the search"), this, true);
				return;
			}
			string id = App.save_search(name, root, pattern, content);
			destroy();
			pane.open_virtual_search(id);
			return;
		}

		string save_name = txt_save_name.text.strip();
		if (save_name.length > 0){
			App.save_search(save_name, root, pattern, content);
		}

		destroy();

		pane.open_virtual_search_results(root, pattern, content);
	}
}
