/*
 * BulkRenameDialog.vala
 *
 * Copyright 2012-2026 Tony George <teejeetech@gmail.com>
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

public class BulkRenameDialog : Gtk.Dialog {

	private Gee.ArrayList<FileItem> items = new Gee.ArrayList<FileItem>();

	// controls
	private Gtk.Entry txt_find;
	private Gtk.Entry txt_replace;
	private Gtk.CheckButton chk_regex;
	private Gtk.CheckButton chk_match_case;
	private Gtk.ComboBoxText cmb_transform;
	private Gtk.SpinButton spin_start;
	private Gtk.SpinButton spin_step;
	private Gtk.SpinButton spin_digits;
	private Gtk.ComboBoxText cmb_number_mode;
	private Gtk.Entry txt_extension;

	// preview
	private Gtk.TreeView treeview;
	private Gtk.ListStore store;
	private Gtk.Label lbl_summary;

	// resulting names, one per item (index aligned with items)
	private string[] new_names = {};
	private string[] preview_errors = {};

	// state
	private FileViewList view;
	private FileViewPane pane;

	// constructor -------------------------------------------------

	public BulkRenameDialog(FileViewPane parent_pane, Gee.ArrayList<FileItem> selected_items){
		
		Object(use_header_bar: -1);

		set_transient_for(App.main_window);
		set_modal(true);
		window_position = WindowPosition.CENTER_ON_PARENT;
		resizable = true;
		deletable = true;
		icon = get_app_icon(16);
		title = _("Bulk Rename");

		pane = parent_pane;
		view = pane.view;

		foreach(var item in selected_items){
			if (item.is_local && !(item is FileItemCloud) && !(item is FileItemArchive) && !item.is_trash){
				items.add(item);
			}
		}

		init_ui();

		refresh_preview();
	}

	private void init_ui(){

		set_default_size(760, 520);

		var vbox_main = get_content_area() as Gtk.Box;
		vbox_main.margin = 12;
		vbox_main.spacing = 8;

		// options grid -------------------------

		var grid = new Gtk.Grid();
		grid.row_spacing = 6;
		grid.column_spacing = 8;
		vbox_main.add(grid);

		int row = 0;

		// find / replace
		grid.attach(new_label(_("Find")), 0, row, 1, 1);

		txt_find = new Gtk.Entry();
		txt_find.hexpand = true;
		txt_find.placeholder_text = _("Text to find in the file name");
		grid.attach(txt_find, 1, row, 1, 1);
		txt_find.changed.connect(() => { refresh_preview(); });

		grid.attach(new_label(_("Replace")), 2, row, 1, 1);

		txt_replace = new Gtk.Entry();
		txt_replace.hexpand = true;
		txt_replace.placeholder_text = _("Replacement text");
		grid.attach(txt_replace, 3, row, 1, 1);
		txt_replace.changed.connect(() => { refresh_preview(); });

		row++;

		// regex / case options
		chk_regex = new Gtk.CheckButton.with_label(_("Regular expression"));
		grid.attach(chk_regex, 1, row, 1, 1);
		chk_regex.toggled.connect(() => { refresh_preview(); });

		chk_match_case = new Gtk.CheckButton.with_label(_("Match case"));
		grid.attach(chk_match_case, 3, row, 1, 1);
		chk_match_case.toggled.connect(() => { refresh_preview(); });

		row++;

		// case transform
		grid.attach(new_label(_("Case")), 0, row, 1, 1);

		cmb_transform = new Gtk.ComboBoxText();
		cmb_transform.append_text(_("No change"));
		cmb_transform.append_text(_("lowercase"));
		cmb_transform.append_text(_("UPPERCASE"));
		cmb_transform.append_text(_("Title Case"));
		cmb_transform.active = 0;
		grid.attach(cmb_transform, 1, row, 1, 1);
		cmb_transform.changed.connect(() => { refresh_preview(); });

		// extension
		grid.attach(new_label(_("Extension")), 2, row, 1, 1);

		txt_extension = new Gtk.Entry();
		txt_extension.placeholder_text = _("e.g. txt or .jpg (leave empty to keep)");
		grid.attach(txt_extension, 3, row, 1, 1);
		txt_extension.changed.connect(() => { refresh_preview(); });

		row++;

		// numbering
		grid.attach(new_label(_("Numbering")), 0, row, 1, 1);

		cmb_number_mode = new Gtk.ComboBoxText();
		cmb_number_mode.append_text(_("None"));
		cmb_number_mode.append_text(_("Prefix"));
		cmb_number_mode.append_text(_("Suffix"));
		cmb_number_mode.active = 0;
		grid.attach(cmb_number_mode, 1, row, 1, 1);
		cmb_number_mode.changed.connect(() => { refresh_preview(); });

		var box_numbers = new Gtk.Box(Orientation.HORIZONTAL, 6);
		grid.attach(box_numbers, 2, row, 2, 1);

		box_numbers.add(new_label(_("Start")));
		spin_start = new Gtk.SpinButton.with_range(0, 1000000, 1);
		spin_start.value = 1;
		box_numbers.add(spin_start);
		spin_start.value_changed.connect(() => { refresh_preview(); });

		box_numbers.add(new_label(_("Step")));
		spin_step = new Gtk.SpinButton.with_range(1, 1000, 1);
		spin_step.value = 1;
		box_numbers.add(spin_step);
		spin_step.value_changed.connect(() => { refresh_preview(); });

		box_numbers.add(new_label(_("Digits")));
		spin_digits = new Gtk.SpinButton.with_range(1, 8, 1);
		spin_digits.value = 2;
		box_numbers.add(spin_digits);
		spin_digits.value_changed.connect(() => { refresh_preview(); });

		row++;

		// preview -----------------------------

		var frame = new Gtk.Frame(_("Preview"));
		frame.margin_top = 4;
		vbox_main.add(frame);

		var scrolled = new Gtk.ScrolledWindow(null, null);
		scrolled.set_shadow_type(ShadowType.ETCHED_IN);
		scrolled.hscrollbar_policy = PolicyType.AUTOMATIC;
		scrolled.vscrollbar_policy = PolicyType.AUTOMATIC;
		scrolled.expand = true;
		scrolled.set_size_request(-1, 360);
		frame.add(scrolled);

		treeview = new Gtk.TreeView();
		treeview.get_selection().mode = Gtk.SelectionMode.NONE;
		treeview.headers_clickable = false;
		scrolled.add(treeview);

		add_column(_("Current name"), 0);
		add_column(_("New name"), 1);
		add_column(_("Status"), 2);

		store = new Gtk.ListStore(3, typeof(string), typeof(string), typeof(string));
		treeview.set_model(store);

		lbl_summary = new Gtk.Label("");
		lbl_summary.xalign = 0.0f;
		lbl_summary.margin_top = 4;
		vbox_main.add(lbl_summary);

		// action area -------------------------

		var btn_cancel = (Gtk.Button) add_button(_("Cancel"), Gtk.ResponseType.CANCEL);
		btn_cancel.clicked.connect(() => { destroy(); });

		var btn_ok = (Gtk.Button) add_button(_("Rename"), Gtk.ResponseType.OK);
		btn_ok.clicked.connect(() => { apply(); });

		show_all();
	}

	private Gtk.Label new_label(string text){
		var label = new Gtk.Label(text);
		label.xalign = 0.0f;
		return label;
	}
		private void add_column(string title, int index){

		var col = new Gtk.TreeViewColumn();
		col.title = title;
		col.resizable = true;
		col.expand = (index == 0 || index == 1);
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

	// preview generation ------------------------------------------

	private void refresh_preview(){

		compute_new_names();

		store.clear();

		int changed = 0;
		int conflicts = 0;
		int invalid = 0;

		for (int i = 0; i < items.size; i++){
			string old_name = items[i].file_name;
			string new_name = new_names[i];
			string status = "";

			if (preview_errors[i].length > 0){
				status = preview_errors[i];
				invalid++;
			}
			else if (new_name != old_name){
				status = _("Renamed");
				changed++;
			}
			else{
				status = _("Unchanged");
			}

			TreeIter iter;
			store.append(out iter);
			store.set(iter, 0, old_name, -1);
			store.set(iter, 1, new_name, -1);
			store.set(iter, 2, status, -1);
		}

		// count conflicts across the set and against existing files
		conflicts = count_conflicts();
		if ((conflicts > 0) || (invalid > 0)){
			lbl_summary.label = _("%d will be renamed, %d conflict(s), %d invalid").printf(
				changed, conflicts, invalid);
		}
		else{
			lbl_summary.label = _("%d of %d item(s) will be renamed").printf(changed, items.size);
		}
	}

	private void compute_new_names(){

		new_names = new string[items.size];
		preview_errors = new string[items.size];

		var options = new BulkRenameOptions();
		options.find = txt_find.text;
		options.replace = txt_replace.text;
		options.use_regex = chk_regex.active;
		options.match_case = chk_match_case.active;
		options.transform = (BulkNameTransform) cmb_transform.active;
		options.number_mode = (BulkNumberMode) cmb_number_mode.active;
		options.start = (int) spin_start.value;
		options.step = (int) spin_step.value;
		options.digits = (int) spin_digits.value;
		options.new_extension = txt_extension.text.strip();

		var names = new ArrayList<string>();
		foreach (var item in items){ names.add(item.file_name); }

		var results = BulkRenamer.compute(names, options);

		for (int i = 0; i < items.size; i++){
			new_names[i] = results[i].new_name;
			preview_errors[i] = results[i].error;
		}
	}

	// conflict checking -------------------------------------------

	private int count_conflicts(){

		int conflicts = 0;

		// targets that collide with each other, or with an existing file that is
		// not itself being renamed (the renames are applied in two phases, so a
		// target naming a selected item that moves away is fine)
		var target_map = new HashMap<string, int>();

		for (int i = 0; i < items.size; i++){
			if (preview_errors[i].length > 0){ continue; }
			string new_name = new_names[i];
			string new_path = path_combine(items[i].file_location, new_name);

			if (target_map.has_key(new_path)){
				conflicts++;
				continue;
			}
			target_map[new_path] = i;

			if (new_name == items[i].file_name){ continue; }

			if (file_or_dir_exists(new_path) && !path_vacated_by_rename(new_path)){
				conflicts++;
			}
		}

		return conflicts;
	}

	/* True if a selected item currently lives at 'path' and will be renamed
	 * away from it, so the path becomes free. A selected item that keeps its
	 * name does NOT vacate the path. */

	private bool path_vacated_by_rename(string path){

		for (int i = 0; i < items.size; i++){
			if (items[i].file_path == path){
				return (new_names[i] != items[i].file_name);
			}
		}

		return false;
	}

	// apply --------------------------------------------------------

	private void apply(){

		if (items.size == 0){
			destroy();
			return;
		}

		compute_new_names();

		int conflicts = count_conflicts();

		if (conflicts > 0){
			gtk_messagebox(_("Conflicts"), _("Some new names conflict with existing files or with each other. Adjust the options and try again."), this, true);
			return;
		}

		foreach(string err in preview_errors){
			if (err.length > 0){
				gtk_messagebox(_("Invalid file name"), err, this, true);
				return;
			}
		}

		// two-phase rename: map every target to a temporary unique name first,
		// then to the final name, so swaps (a->b, b->a) and chains work safely
		var moving = new Gee.ArrayList<int>();
		var temp_paths = new HashMap<int, string>();

		for (int i = 0; i < items.size; i++){
			if (new_names[i] != items[i].file_name){
				moving.add(i);
			}
		}

		if (moving.size == 0){
			destroy();
			return;
		}

		// phase 1: move each to a unique temporary name in its own folder
		bool failed = false;
		foreach(int i in moving){
			var item = items[i];
			string temp_name = ".polo-rename-%s.tmp".printf(random_string(10));
			string temp_path = path_combine(item.file_location, temp_name);

			if (FileUtils.rename(item.file_path, temp_path) != 0){
				print_error(_("Failed to rename") + ": " + item.file_path);
				failed = true;
				// roll back already renamed items to their original names
				rollback_temp(temp_paths);
				temp_paths.clear();
				break;
			}
			temp_paths[i] = temp_path;
		}

		if (failed){
			refresh_preview();
			destroy();
			return;
		}

		// phase 2: temp name -> final name
		var changed_pairs = new ArrayList<UndoPair>();

		foreach(int i in moving){
			var item = items[i];
			string final_path = path_combine(item.file_location, new_names[i]);
			string temp_path = temp_paths[i];

			if (FileUtils.rename(temp_path, final_path) != 0){
				print_error(_("Failed to rename") + ": " + final_path);
			}
			else{
				var pair = new UndoPair();
				pair.from = item.file_path;
				pair.to = final_path;
				changed_pairs.add(pair);
			}
		}

		if (changed_pairs.size > 0){
			App.undo.push_renames(changed_pairs);
		}

		// refresh the view so renamed items are listed and selected
		view.refresh(true, false);

		destroy();
	}

	private void rollback_temp(HashMap<int, string> temp_paths){

		foreach(int i in temp_paths.keys){
			string temp_path = temp_paths[i];
			string original = items[i].file_path;
			if (file_exists(temp_path)){
				FileUtils.rename(temp_path, original);
			}
		}
	}

	private void print_error(string msg){
		log_error(msg);
	}
}
