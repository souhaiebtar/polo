/*
 * DuplicateFinderBox.vala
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

/* Duplicate file finder.
 *
 * Finds files with identical content among the selected files and folders:
 * the list is enumerated first, files are grouped by size (files with a
 * unique size cannot be duplicates and are never hashed), and only files in
 * groups of two or more are checksummed (MD5) to confirm identical content.
 *
 * The result is a flat list grouped by checksum, with a toggle per row. The
 * first file of each group is kept unselected by default ("keep this one"),
 * leaving the extra copies selected so they can be moved to trash or deleted
 * in one go. Each row shows the full path, size and group number. */

public class DuplicateFinderBox : Gtk.Box {

	private Gtk.TreeView treeview;
	private ScrolledWindow scrolled_treeview;
	private Gtk.ListStore store;

	// columns
	private Gtk.TreeViewColumn col_name;
	private Gtk.TreeViewColumn col_size;
	private Gtk.TreeViewColumn col_group;

	public Gee.ArrayList<FileItem> items = new Gee.ArrayList<FileItem>();
	public Gee.ArrayList<FileItem> source_items = new Gee.ArrayList<FileItem>();
	public string basepath = "";

	// parents
	public FileViewTab tab;
	public LayoutPanel panel;
	public MainWindow window;

	public Gtk.Frame frame_progress;
	public Gtk.Label lbl_status;
	public Gtk.Label lbl_stats;
	public Gtk.ProgressBar progressbar;

	public Gtk.Frame frame_results;
	public Gtk.Label lbl_results;
	private Gtk.Button btn_select_dupes;
	private Gtk.Button btn_trash;
	private Gtk.Button btn_delete;

	// threading state
	private bool running = false;
	private bool cancelled = false;

	private int64 files_scanned = 0;
	private int64 files_to_hash = 0;
	private int64 files_hashed = 0;
	private int64 groups_found = 0;
	private int64 bytes_duplicated = 0;
	private string current_file = "";

	// rows kept for refresh; each has a FileItem, group id and keep flag
	private Gee.ArrayList<DuplicateRow> rows = new Gee.ArrayList<DuplicateRow>();

	// row model object
	public class DuplicateRow : GLib.Object{
		public FileItem item;
		public string hash = "";
		public int64 size = 0;
		public bool selected = true; // ticked for removal
		public bool keeper = false;  // first copy of each group (kept)
	}

	// constructor -------------------------------------------------

	public DuplicateFinderBox(FileViewTab parent_tab){
		//base(Gtk.Orientation.VERTICAL, 6); // issue with vala
		Object(orientation: Gtk.Orientation.VERTICAL, spacing: 0);

		margin = 0;

		log_debug("DuplicateFinderBox: DuplicateFinderBox()");

		tab = parent_tab;
		panel = tab.panel;
		window = App.main_window;

		init_ui();
	}

	private void init_ui(){
		init_treeview();
		init_progress_panel();
		init_results_panel();
		gtk_hide(frame_progress);
		gtk_hide(frame_results);
	}

	// progress panel ---------------------------------------------

	private void init_progress_panel(){

		var frame = new Gtk.Frame(null);
		frame.margin = 3;
		add(frame);
		frame_progress = frame;

		var contents = new Gtk.Box(Orientation.VERTICAL, 6);
		contents.margin = 6;
		frame.add(contents);

		var hbox_outer = new Gtk.Box(Orientation.HORIZONTAL, 6);
		contents.add(hbox_outer);

		var vbox_outer = new Gtk.Box(Orientation.VERTICAL, 6);
		hbox_outer.add(vbox_outer);

		var hbox = new Gtk.Box(Orientation.HORIZONTAL, 6);
		vbox_outer.add(hbox);

		var spinner = new Gtk.Spinner();
		spinner.start();
		hbox.add(spinner);

		var label = new Gtk.Label("");
		label.xalign = 0.0f;
		label.ellipsize = Pango.EllipsizeMode.END;
		label.max_width_chars = 100;
		hbox.add(label);
		lbl_status = label;

		progressbar = new Gtk.ProgressBar();
		progressbar.fraction = 0;
		progressbar.hexpand = true;
		vbox_outer.add(progressbar);

		label = new Gtk.Label("...");
		label.xalign = 0.0f;
		vbox_outer.add(label);
		lbl_stats = label;

		var button = new Gtk.Button.with_label("");
		button.label = "";
		button.image = IconManager.lookup_image("process-stop", 32);
		button.always_show_image = true;
		button.set_tooltip_text(_("Cancel"));
		hbox_outer.add(button);

		button.clicked.connect(()=>{
			cancelled = true;
		});
	}

	// results panel ---------------------------------------------

	private void init_results_panel(){

		var frame = new Gtk.Frame(null);
		add(frame);
		frame_results = frame;

		var contents = new Gtk.Box(Orientation.VERTICAL, 6);
		contents.margin = 6;
		frame.add(contents);

		var hbox = new Gtk.Box(Orientation.HORIZONTAL, 6);
		contents.add(hbox);

		var label = new Gtk.Label("");
		label.xalign = 0.0f;
		label.hexpand = true;
		hbox.add(label);
		lbl_results = label;

		btn_select_dupes = new Gtk.Button.with_label(_("Select Duplicates"));
		btn_select_dupes.set_tooltip_text(_("Keep the first copy of each group, select the rest"));
		hbox.add(btn_select_dupes);
		btn_select_dupes.clicked.connect(()=>{
			select_duplicates();
		});

		btn_trash = new Gtk.Button.with_label(_("Move to Trash"));
		btn_trash.set_tooltip_text(_("Move selected duplicate files to the trash"));
		hbox.add(btn_trash);
		btn_trash.clicked.connect(()=>{
			remove_selected(true);
		});

		btn_delete = new Gtk.Button.with_label(_("Delete"));
		btn_delete.set_tooltip_text(_("Delete selected duplicate files permanently"));
		hbox.add(btn_delete);
		btn_delete.clicked.connect(()=>{
			remove_selected(false);
		});

		var btn_close = new Gtk.Button.with_label(_("Close"));
		btn_close.image = IconManager.lookup_image("process-stop", 16);
		btn_close.always_show_image = true;
		hbox.add(btn_close);
		btn_close.clicked.connect(()=>{
			tab.close_tab();
		});
	}

	// treeview ---------------------------------------------------

	private void init_treeview(){

		treeview = new Gtk.TreeView();
		treeview.get_selection().mode = Gtk.SelectionMode.SINGLE;
		treeview.headers_clickable = false;
		treeview.rubber_banding = false;
		treeview.has_tooltip = true;
		treeview.enable_search = true;

		scrolled_treeview = new ScrolledWindow(null, null);
		scrolled_treeview.set_shadow_type(ShadowType.ETCHED_IN);
		scrolled_treeview.hscrollbar_policy = PolicyType.AUTOMATIC;
		scrolled_treeview.vscrollbar_policy = PolicyType.AUTOMATIC;
		scrolled_treeview.add(treeview);
		scrolled_treeview.expand = true;
		this.add(scrolled_treeview);

		add_col_name();
		add_col_size();
		add_col_group();
	}

	private void add_col_name(){

		var col = new Gtk.TreeViewColumn();
		col.title = _("File");
		col.resizable = true;
		col.expand = true;
		treeview.append_column(col);
		col_name = col;

		var cell_toggle = new Gtk.CellRendererToggle();
		cell_toggle.activatable = true;
		col.pack_start(cell_toggle, false);

		cell_toggle.toggled.connect((path) => {

			TreeIter iter;
			if (!store.get_iter_from_string(out iter, path)){ return; }

			DuplicateRow row;
			store.get(iter, 1, out row, -1);

			bool selected;
			store.get(iter, 0, out selected, -1);

			selected = !selected;
			row.selected = selected;
			store.set(iter, 0, selected, -1);

			update_results_label();
		});

		col.set_cell_data_func(cell_toggle, (cell_layout, cell, model, iter) => {
			bool selected;
			model.get(iter, 0, out selected, -1);
			((Gtk.CellRendererToggle) cell).active = selected;
		});

		var cell_pix = new Gtk.CellRendererPixbuf();
		col.pack_start(cell_pix, false);

		col.set_cell_data_func(cell_pix, (cell_layout, cell, model, iter) => {
			DuplicateRow row;
			model.get(iter, 1, out row, -1);
			var pixcell = cell as Gtk.CellRendererPixbuf;
			pixcell.pixbuf = row.item.get_image(22, false, false, false, null);
		});

		var cell_text = new Gtk.CellRendererText();
		cell_text.ellipsize = Pango.EllipsizeMode.END;
		col.pack_start(cell_text, true);

		col.set_cell_data_func(cell_text, (cell_layout, cell, model, iter) => {
			DuplicateRow row;
			model.get(iter, 1, out row, -1);
			var crt = cell as Gtk.CellRendererText;

			if (basepath.length > 0 && row.item.file_path.has_prefix(basepath)){
				crt.text = row.item.file_path[basepath.length : row.item.file_path.length];
			}
			else{
				crt.text = row.item.file_path;
			}
			crt.scale = App.listview_font_scale;
		});
	}

	private void add_col_size(){

		var col = new Gtk.TreeViewColumn();
		col.title = _("Size");
		col.resizable = true;
		col.min_width = 90;
		treeview.append_column(col);
		col_size = col;

		var cell_text = new Gtk.CellRendererText();
		col.pack_start(cell_text, true);

		col.set_cell_data_func(cell_text, (cell_layout, cell, model, iter) => {
			DuplicateRow row;
			model.get(iter, 1, out row, -1);
			((Gtk.CellRendererText) cell).text = format_file_size((uint64) row.size);
		});
	}

	private void add_col_group(){

		var col = new Gtk.TreeViewColumn();
		col.title = _("Group");
		col.resizable = true;
		col.min_width = 60;
		treeview.append_column(col);
		col_group = col;

		var cell_text = new Gtk.CellRendererText();
		col.pack_start(cell_text, true);

		col.set_cell_data_func(cell_text, (cell_layout, cell, model, iter) => {
			DuplicateRow row;
			model.get(iter, 1, out row, -1);
			((Gtk.CellRendererText) cell).text = row.hash;
		});
	}

	// search ------------------------------------------------------

	public void find(Gee.ArrayList<FileItem> _source_items){

		log_debug("DuplicateFinderBox: find()");

		if (running){ return; }

		source_items = _source_items;

		if (source_items.size > 0){
			basepath = source_items[0].is_directory ? source_items[0].file_path : source_items[0].file_location;
			if (basepath.length > 0 && !basepath.has_suffix("/")){ basepath += "/"; }
		}

		items.clear();
		rows.clear();
		files_scanned = 0;
		files_to_hash = 0;
		files_hashed = 0;
		groups_found = 0;
		bytes_duplicated = 0;
		current_file = "";

		tab.tab_name = _("Duplicate Files");

		lbl_status.label = _("Listing files...");
		lbl_stats.label = "";
		progressbar.fraction = 0.0;

		gtk_show(frame_progress);
		gtk_hide(frame_results);

		refresh(); // empty store

		running = true;
		cancelled = false;

		// status timer: updates the progress display while the worker runs
		Timeout.add(250, () => {

			if (!running) { return false; }

			lbl_stats.label = _("%lld file(s) scanned, %lld file(s) hashed of %lld").printf(
				files_scanned, files_hashed, files_to_hash);

			if ((progressbar.fraction + 0.01) < 1.0){
				progressbar.fraction += 0.01;
			}

			if (cancelled){
				gtk_hide(frame_progress);
			}

			return running;
		});

		try {
			Thread.create<void> (finder_thread, true);
		}
		catch (Error e){
			log_error("DuplicateFinderBox: find(): thread error");
			log_error(e.message);
			running = false;
		}
	}

	private void finder_thread(){

		finder_worker();

		running = false;

		if (cancelled){
			// run on the main loop: the GUI can only be touched from there
			Timeout.add(10, () => {
				gtk_hide(frame_progress);
				return false;
			});
			return;
		}

		Timeout.add(10, () => {
			refresh();
			gtk_hide(frame_progress);
			gtk_show(frame_results);
			update_results_label();
			return false;
		});
	}

	private bool finder_worker(){

		// 1. enumerate the selection recursively, collecting regular files
		enumerate_items(source_items);

		if (cancelled){ return true; }

		var paths = new ArrayList<string>();
		var sizes = new ArrayList<int64?>();
		var path_to_item = new HashMap<string, FileItem>();

		foreach(var item in items){
			if (file_exists(item.file_path)){
				paths.add(item.file_path);
				sizes.add((int64?) item.file_size);
				path_to_item[item.file_path] = item;
			}
		}

		files_hashed = 0;

		// 2./3. size grouping then MD5 confirmation, in DuplicateFinder
		var groups = DuplicateFinder.find(paths, sizes, (path) => {
			if (cancelled){ return null; }
			files_hashed++;
			return file_checksum(path, ChecksumType.MD5);
		}, out files_to_hash);

		if (cancelled){ return true; }

		// 4. build the result rows: the first file of each group is the keeper
		// (unticked), the others are duplicates (ticked for removal)
		int group_id = 0;
		int64 extra_bytes = 0;

		foreach(var group in groups){

			group_id++;

			for (int i = 0; i < group.paths.size; i++){

				string path = group.paths[i];
				FileItem? item = path_to_item[path];
				if (item == null){ continue; }

				var row = new DuplicateRow();
				row.item = item;
				row.size = group.size;
				row.hash = "group-%d".printf(group_id);
				row.keeper = (i == 0);
				row.selected = (i > 0);

				rows.add(row);

				if (i > 0){ extra_bytes += group.size; }
			}
		}

		groups_found = group_id;
		bytes_duplicated = extra_bytes;

		return true;
	}

	private void enumerate_items(Gee.ArrayList<FileItem> list){

		var stack = new Gee.ArrayList<FileItem>();

		foreach(var item in list){ stack.add(item); }

		while (stack.size > 0){
			if (cancelled){ break; }

			var item = stack.remove_at(stack.size - 1);

			if (item.is_directory){
				if (item.is_symlink){ continue; }

				item.query_children(1, false);

				foreach(var child in item.children.values){
					if (child.is_symlink){ continue; }
					if (child.is_directory){
						stack.add(child);
					}
					else if (child.file_size > 0){
						items.add(child);
						files_scanned++;
					}
				}
			}
			else if (item.file_size > 0 && !item.is_symlink){
				items.add(item);
				files_scanned++;
			}
		}
	}

	// results -----------------------------------------------------

	private void refresh(){

		treeview.model = null;

		store = new Gtk.ListStore(2, typeof(bool), typeof(DuplicateRow));

		foreach(var row in rows){
			TreeIter iter;
			store.append(out iter);
			store.set(iter, 0, row.selected, -1);
			store.set(iter, 1, row, -1);
		}

		treeview.set_model(store);
		treeview.columns_autosize();
	}

	private void update_results_label(){

		int64 selected_count = 0;
		int64 selected_bytes = 0;

		foreach(var row in rows){
			if (row.selected){
				selected_count++;
				selected_bytes += row.size;
			}
		}

		if (rows.size == 0){
			lbl_results.label = _("No duplicate files found");
		}
		else{
			int extra = (int) rows.size - (int) groups_found;
			lbl_results.label = _("%d duplicate file(s) in %d group(s), %s wasted (selected: %d, %s)").printf(
				extra, (int) groups_found, format_file_size((uint64) bytes_duplicated),
				(int) selected_count, format_file_size((uint64) selected_bytes));
		}

		btn_trash.sensitive = (selected_count > 0);
		btn_delete.sensitive = (selected_count > 0);
	}

	public void select_duplicates(){

		foreach(var row in rows){
			row.selected = !row.keeper;
		}

		refresh();
		update_results_label();
	}

	public void select_all_copies(){

		foreach(var row in rows){
			row.selected = true;
		}

		refresh();
		update_results_label();
	}

	public Gee.ArrayList<FileItem> get_selected_items(){

		var list = new Gee.ArrayList<FileItem>();

		foreach(var row in rows){
			if (row.selected){ list.add(row.item); }
		}

		return list;
	}

	// removal -----------------------------------------------------

	private void remove_selected(bool trash){

		var selected = get_selected_items();
		if (selected.size == 0){ return; }

		string txt = trash ? _("Move duplicate files to trash?") : _("Delete duplicate files permanently?");
		string msg = _("%d file(s) will be removed").printf(selected.size);

		if (gtk_messagebox_yes_no(txt, msg, window, true) != Gtk.ResponseType.YES){
			return;
		}

		var files = selected.to_array();
		var task = new FileTask();

		// recompute the list once the removal task finishes (it runs in a thread)
		task.complete.connect(()=>{
			Timeout.add(10, ()=>{
				recount_rows();
				return false;
			});
		});

		if (trash){
			task.trash_items(null, files, window);
		}
		else{
			task.delete_items(null, files, window);
		}
	}

	/* Rebuilds the rows from what is still on disk: a group with one member
	 * left is no longer a duplicate and is dropped; the remaining group's
	 * counts and wasted bytes are recalculated. */

	private void recount_rows(){

		var by_group = new HashMap<string, ArrayList<DuplicateRow>>();

		foreach(var row in rows){
			if (!file_exists(row.item.file_path)){ continue; }
			if (!by_group.has_key(row.hash)){ by_group[row.hash] = new ArrayList<DuplicateRow>(); }
			by_group[row.hash].add(row);
		}

		var remaining = new ArrayList<DuplicateRow>();
		int64 extra_bytes = 0;
		int groups = 0;

		foreach(var group in by_group.values){
			if (group.size < 2){ continue; }
			groups++;
			for (int i = 0; i < group.size; i++){
				var row = group[i];
				row.keeper = (i == 0);
				row.selected = (i > 0);
				remaining.add(row);
				if (i > 0){ extra_bytes += row.size; }
			}
		}

		rows = remaining;
		groups_found = groups;
		bytes_duplicated = extra_bytes;

		refresh();
		update_results_label();
	}
}
