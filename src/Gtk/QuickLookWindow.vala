/*
 * QuickLookWindow.vala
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

using GLib;
using Gtk;
using Gee;

using TeeJee.Logging;
using TeeJee.FileSystem;
using TeeJee.JsonHelper;
using TeeJee.ProcessHelper;
using TeeJee.GtkHelper;
using TeeJee.System;
using TeeJee.Misc;

/* Quick Look: a large preview of the selected file or folder, opened with the
 * Space key in any file view. Images are shown at full size, text and code
 * files are shown in a text view, PDF first pages are rendered with pdftoppm
 * (or ghostscript), media files show their thumbnail and basic properties, and
 * folders list their contents. Arrow keys move to the next/previous sibling
 * in the current selection, Escape or Space closes the window. */

public class QuickLookWindow : Gtk.Window {

	private FileViewList view;
	private LayoutPanel panel;

	private FileItem? current_item = null;
	private Gee.ArrayList<FileItem> siblings = new Gee.ArrayList<FileItem>();
	private int current_index = -1;

	private Gtk.Box vbox_main;
	private Gtk.Label lbl_title;
	private Gtk.Label lbl_details;
	private Gtk.Stack stack;

	private Gtk.Image img_image;
	private Gtk.Label lbl_image_info;

	private Gtk.TextView txt_text;
	private Gtk.ScrolledWindow scrolled_text;
	private Gtk.Label lbl_text_info;

	private Gtk.Label lbl_unsupported;
	private Gtk.ListStore dir_store;
	private Gtk.TreeView tree_dir;
	private Gtk.Label lbl_dir_info;

	// temp file for rendered PDF pages
	private string temp_pdf_image = "";

	private Gdk.Pixbuf? current_preview = null;

	// the page to show; show_all() resets a Gtk.Stack to its first child, so the
	// chosen page is re-applied after the window is shown (see apply_page())
	private string current_page = "unsupported";

	// limit for reading text previews
	private const int64 TEXT_PREVIEW_LIMIT = 512 * 1024;
	// maximum entries shown for a folder preview
	private const int DIR_PREVIEW_LIMIT = 200;

	public QuickLookWindow(FileViewPane pane){

		set_transient_for(App.main_window);
		set_modal(false);
		window_position = WindowPosition.CENTER_ON_PARENT;
		resizable = true;
		deletable = true;
		icon = get_app_icon(16);
		title = _("Quick Look");

		view = pane.view;
		panel = pane.panel;

		init_ui();

		// load the file selected in the view
		var selected = view.get_selected_items();
		if (selected.size == 0){
			if (view.current_item != null){
				selected.add(view.current_item);
			}
		}

		build_siblings(selected);

		if (siblings.size > 0){
			show_item(siblings[0]);
		}

		// keyboard handling: Space/Escape closes, arrows browse siblings
		key_press_event.connect(on_key_press_event);
		delete_event.connect(() => {
			cleanup();
			return false;
		});
	}

	~QuickLookWindow(){
		cleanup();
	}

	private void cleanup(){
		if (temp_pdf_image.length > 0){
			FileUtils.unlink(temp_pdf_image);
			temp_pdf_image = "";
		}
	}

	private void init_ui(){

		set_default_size(900, 640);

		vbox_main = new Gtk.Box(Orientation.VERTICAL, 6);
		vbox_main.margin = 8;
		add(vbox_main);

		// header (file name and properties)
		lbl_title = new Gtk.Label("");
		lbl_title.xalign = 0.0f;
		lbl_title.set_use_markup(true);
		lbl_title.ellipsize = Pango.EllipsizeMode.MIDDLE;
		vbox_main.add(lbl_title);

		lbl_details = new Gtk.Label("");
		lbl_details.xalign = 0.0f;
		lbl_details.ellipsize = Pango.EllipsizeMode.END;
		vbox_main.add(lbl_details);

		stack = new Gtk.Stack();
		stack.hexpand = true;
		stack.vexpand = true;
		vbox_main.add(stack);

		// image page ---------------------------

		var box_image = new Gtk.Box(Orientation.VERTICAL, 6);
		stack.add_named(box_image, "image");

		img_image = new Gtk.Image();
		img_image.hexpand = true;
		img_image.vexpand = true;
		img_image.xalign = 0.5f;
		img_image.yalign = 0.5f;
		box_image.add(img_image);

		lbl_image_info = new Gtk.Label("");
		lbl_image_info.xalign = 0.0f;
		box_image.add(lbl_image_info);

		// text page ----------------------------

		var box_text = new Gtk.Box(Orientation.VERTICAL, 6);
		stack.add_named(box_text, "text");

		scrolled_text = new Gtk.ScrolledWindow(null, null);
		scrolled_text.set_shadow_type(ShadowType.ETCHED_IN);
		scrolled_text.hscrollbar_policy = PolicyType.AUTOMATIC;
		scrolled_text.vscrollbar_policy = PolicyType.AUTOMATIC;
		scrolled_text.hexpand = true;
		scrolled_text.vexpand = true;
		box_text.add(scrolled_text);

		txt_text = new Gtk.TextView();
		txt_text.editable = false;
		txt_text.cursor_visible = false;
		txt_text.wrap_mode = Gtk.WrapMode.NONE;
		txt_text.monospace = true;
		scrolled_text.add(txt_text);

		lbl_text_info = new Gtk.Label("");
		lbl_text_info.xalign = 0.0f;
		box_text.add(lbl_text_info);

		// directory page -------------------------

		var box_dir = new Gtk.Box(Orientation.VERTICAL, 6);
		stack.add_named(box_dir, "dir");

		var scrolled_dir = new Gtk.ScrolledWindow(null, null);
		scrolled_dir.set_shadow_type(ShadowType.ETCHED_IN);
		scrolled_dir.hscrollbar_policy = PolicyType.AUTOMATIC;
		scrolled_dir.vscrollbar_policy = PolicyType.AUTOMATIC;
		scrolled_dir.hexpand = true;
		scrolled_dir.vexpand = true;
		box_dir.add(scrolled_dir);

		tree_dir = new Gtk.TreeView();
		tree_dir.get_selection().mode = Gtk.SelectionMode.NONE;
		scrolled_dir.add(tree_dir);

		var col = new Gtk.TreeViewColumn();
		col.title = _("Name");
		col.expand = true;
		tree_dir.append_column(col);
		var cell_text = new Gtk.CellRendererText();
		cell_text.ellipsize = Pango.EllipsizeMode.END;
		col.pack_start(cell_text, true);
		col.set_attributes(cell_text, "text", 0);

		var col_size = new Gtk.TreeViewColumn();
		col_size.title = _("Size");
		col_size.min_width = 90;
		tree_dir.append_column(col_size);
		var cell_size = new Gtk.CellRendererText();
		col_size.pack_start(cell_size, true);
		col_size.set_attributes(cell_size, "text", 1);

		var col_type = new Gtk.TreeViewColumn();
		col_type.title = _("Type");
		col_type.min_width = 120;
		tree_dir.append_column(col_type);
		var cell_type = new Gtk.CellRendererText();
		col_type.pack_start(cell_type, true);
		col_type.set_attributes(cell_type, "text", 2);

		dir_store = new Gtk.ListStore(3, typeof(string), typeof(string), typeof(string));
		tree_dir.set_model(dir_store);

		lbl_dir_info = new Gtk.Label("");
		lbl_dir_info.xalign = 0.0f;
		box_dir.add(lbl_dir_info);

		// fallback page -------------------------

		lbl_unsupported = new Gtk.Label("");
		lbl_unsupported.ellipsize = Pango.EllipsizeMode.END;
		stack.add_named(lbl_unsupported, "unsupported");
	}

	// navigation ------------------------------------

	private void build_siblings(Gee.ArrayList<FileItem> selected){

		siblings.clear();
		current_index = -1;

		// the item to show is the first selected item; arrow keys browse all
		// selected items first, then the rest of the folder in display order
		foreach(var item in selected){
			if (is_previewable(item)){ siblings.add(item); }
		}

		if (siblings.size == 0){ return; }

		// add the remaining items of the folder so arrow keys can browse
		if ((view.current_item != null) && view.is_normal_directory){
			var children = view.current_item.get_children_sorted();
			foreach(var child in children){
				if (!is_previewable(child)){ continue; }
				bool found = false;
				foreach(var s in siblings){ if (s.file_path == child.file_path){ found = true; break; } }
				if (!found){ siblings.add(child); }
			}
		}
	}

	private bool is_previewable(FileItem item){
		if (item.is_dummy){ return false; }
		return item.is_local && !item.is_trash && !(item is FileItemCloud);
	}

	private bool on_key_press_event(Gdk.EventKey event){

		string key_name = Gdk.keyval_name(event.keyval);

		if ((key_name == "Escape") || (key_name == "space") || (key_name == "Space")){
			cleanup();
			destroy();
			return true;
		}

		if (key_name == "Left" || key_name == "Up"){
			step(-1);
			return true;
		}

		if (key_name == "Right" || key_name == "Down"){
			step(1);
			return true;
		}

		return false;
	}

	private void step(int delta){

		if (siblings.size == 0){ return; }

		int index = current_index + delta;
		if (index < 0){ index = siblings.size - 1; }
		if (index >= siblings.size){ index = 0; }

		show_item(siblings[index]);
	}

	// load ------------------------------------------

	private void show_item(FileItem item){

		current_item = item;

		if (current_index < 0 || siblings[current_index].file_path != item.file_path){
			for (int i = 0; i < siblings.size; i++){
				if (siblings[i].file_path == item.file_path){ current_index = i; break; }
			}
		}

		string title = item.file_name;
		if (title.length == 0){ title = item.file_path; }
		lbl_title.label = "<b>%s</b>".printf(Markup.escape_text(title));

		string type_txt;
		if (item.content_type.length > 0){ type_txt = item.content_type; }
		else { type_txt = item.file_type.to_string(); }

		string size_txt;
		if (item.is_directory){ size_txt = format_file_size((uint64) item.get_dir_size_recursively(true)); }
		else { size_txt = item.file_size_formatted; }

		string modified_txt = "--";
		if (item.modified != null){ modified_txt = item.modified.format("%Y-%m-%d %H:%M"); }

		lbl_details.label = "%s: %s   %s: %s   %s: %s".printf(
			_("Type"), type_txt, _("Size"), size_txt, _("Modified"), modified_txt);

		// clear the previous state
		img_image.pixbuf = null;
		current_preview = null;
		lbl_image_info.label = "";
		lbl_text_info.label = "";
		lbl_unsupported.label = "";
		dir_store.clear();

		if (item.is_directory){
			show_directory(item);
			return;
		}

		if (is_image(item)){
			if (show_image(item)){ return; }
		}
		else if (is_pdf(item)){
			if (show_pdf(item)){ return; }
		}
		else if (is_text(item)){
			if (show_text(item)){ return; }
		}
		else if (is_media(item)){
			if (show_media(item)){ return; }
		}

		show_unsupported(item);
	}

	private bool is_image(FileItem item){
		return item.is_image || item.is_image_gdk_supported;
	}

	private bool is_pdf(FileItem item){
		return item.is_pdf;
	}

	private bool is_text(FileItem item){
		if (item.is_text){ return true; }
		string ext = item.file_extension.down();
		return ext in text_extensions;
	}

	private bool is_media(FileItem item){
		return item.is_audio || item.is_video;
	}

	private static string[] text_extensions = {
		".c", ".h", ".cc", ".cpp", ".hpp", ".cs", ".java", ".js", ".ts", ".py", ".pl", ".rb", ".go", ".rs", ".php",
		".sh", ".bash", ".zsh", ".fish", ".css", ".html", ".htm", ".xml", ".json", ".yaml", ".yml", ".toml",
		".ini", ".cfg", ".conf", ".md", ".markdown", ".txt", ".log", ".csv", ".tsv", ".sql", ".gitignore",
		".desktop", ".service", ".patch", ".diff", ".vala", ".vapi", ".svg", ".tex", ".rst", ".org", ".nfo", ".m3u"
	};

	// page renderers --------------------------------

	private bool show_image(FileItem item){

		// fit into the window while keeping aspect ratio (never upscale)
		try {
			var pix = new Gdk.Pixbuf.from_file_at_scale(item.file_path, 900, 540, true);
			img_image.pixbuf = pix;
			current_preview = pix;
			lbl_image_info.label = "%dx%d".printf(pix.get_width(), pix.get_height());
			set_page("image");
			return true;
		}
		catch (Error e){
			return false;
		}
	}

	private bool show_pdf(FileItem item){

		// render the first page to a jpeg with pdftoppm (poppler-utils)
		string tmp = path_combine(Environment.get_tmp_dir(), "polo-quicklook-%s".printf(random_string(10)));

		bool ok = false;

		if (cmd_exists("pdftoppm")){
			string[] argv = { "pdftoppm", "-jpeg", "-f", "1", "-l", "1", "-scale-to", "1200", "-singlefile", item.file_path, tmp };
			int status = -1;
			try {
				string so, se;
				Process.spawn_sync(null, argv, null, SpawnFlags.SEARCH_PATH, null, out so, out se, out status);
			}
			catch (Error e){ status = -1; }
			if ((status == 0) && file_exists(tmp + ".jpg")){
				ok = true;
				if (temp_pdf_image.length > 0){ FileUtils.unlink(temp_pdf_image); }
				temp_pdf_image = tmp + ".jpg";
			}
		}

		if (!ok && cmd_exists("gs")){
			string[] argv = { "gs", "-q", "-dNOPAUSE", "-dBATCH", "-sDEVICE=jpeg", "-dFirstPage=1", "-dLastPage=1",
				"-r100", "-sOutputFile=%s.jpg".printf(tmp), item.file_path };
			int status = -1;
			try {
				string so, se;
				Process.spawn_sync(null, argv, null, SpawnFlags.SEARCH_PATH, null, out so, out se, out status);
			}
			catch (Error e){ status = -1; }
			if ((status == 0) && file_exists(tmp + ".jpg")){
				ok = true;
				if (temp_pdf_image.length > 0){ FileUtils.unlink(temp_pdf_image); }
				temp_pdf_image = tmp + ".jpg";
			}
		}

		if (ok){
			try {
				var pix = new Gdk.Pixbuf.from_file_at_scale(temp_pdf_image, 900, 540, true);
				img_image.pixbuf = pix;
				current_preview = pix;
				lbl_image_info.label = _("First page preview");
				set_page("image");
				return true;
			}
			catch (Error e){
				return false;
			}
		}

		return false;
	}

	private bool show_text(FileItem item){

		if (!file_exists(item.file_path)){ return false; }

		// read the beginning of the file, skipping files that look binary
		int fd = Posix.open(item.file_path, Posix.O_RDONLY);
		if (fd < 0){ return false; }

		int64 size = file_get_size(item.file_path);
		int64 to_read = (size > TEXT_PREVIEW_LIMIT) ? TEXT_PREVIEW_LIMIT : size;

		uint8[] buffer = new uint8[(int) to_read];
		ssize_t read_bytes = Posix.read(fd, buffer, (size_t) to_read);
		Posix.close(fd);

		if (read_bytes <= 0){ return false; }

		// detect binary content: NUL bytes or too many control characters
		int control = 0;
		for (ssize_t i = 0; i < read_bytes; i++){
			if (buffer[i] == 0){ return false; }
			if ((buffer[i] < 32) && (buffer[i] != '\n') && (buffer[i] != '\r') && (buffer[i] != '\t')){
				control++;
			}
		}
		if (control > read_bytes / 10){ return false; }

		/* Copy the bytes into a NUL terminated buffer and read it as a string.
		 * (Casting a char array shorter than the string and calling substring()
		 * trips the string length assertions.) */
		var sb = new StringBuilder();
		for (ssize_t i = 0; i < read_bytes; i++){ sb.append_c((char) buffer[i]); }
		string text = sb.str;
		if (!text.validate()){
			// not valid UTF-8 (legacy encoding or binary)
			return false;
		}

		txt_text.buffer.text = text;
		if (size > TEXT_PREVIEW_LIMIT){
			lbl_text_info.label = _("Showing first %s of %s").printf(
				format_file_size((uint64) TEXT_PREVIEW_LIMIT), format_file_size((uint64) size));
		}
		else{
			lbl_text_info.label = "%s".printf(format_file_size((uint64) size));
		}
		set_page("text");
		return true;
	}

	private bool show_media(FileItem item){

		// use the thumbnail as a preview, with a little media information
		ThumbTask? task = null;
		Gdk.Pixbuf? pix = item.get_image(512, true, false, false, out task);

		if ((task != null) && !task.completed){
			int waited = 0;
			while (!task.completed && (waited < 3000)){
				sleep(50);
				gtk_do_events();
				waited += 50;
			}
			pix = item.get_image(512, true, false, false, out task);
		}

		if (pix == null){ return false; }

		img_image.pixbuf = pix;
		current_preview = pix;

		// optional metadata via ffprobe/mediainfo when available
		string info = "";
		if (cmd_exists("ffprobe")){
			string[] argv = { "ffprobe", "-v", "quiet", "-show_entries",
				"format=duration:stream=width,height,codec_name", "-of", "default=noprint_wrappers=1:nokey=1", item.file_path };
			int status = -1;
			string so = "", se = "";
			try {
				Process.spawn_sync(null, argv, null, SpawnFlags.SEARCH_PATH, null, out so, out se, out status);
			}
			catch (Error e){ status = -1; }
			if (status == 0){
				info = so.strip().replace("\n", ", ");
			}
		}

		lbl_image_info.label = (info.length > 0) ? info : item.content_type;
		set_page("image");
		return true;
	}

	private void show_directory(FileItem item){

		item.query_children(1, false);

		int shown = 0;
		var children = item.get_children_sorted();

		foreach(var child in children){
			if (shown >= DIR_PREVIEW_LIMIT){ break; }
			if (child.is_hidden){ continue; }

			/* Avoid ternaries with owned strings (getters like file_extension
			 * return owned values; a ternary leaves Vala holding a dangling
			 * temporary). Compute into locals with plain if/else. */
			string size_txt = "-";
			string type_txt = _("Folder");
			if (!child.is_directory){
				size_txt = child.file_size_formatted;
				if (child.content_type.length > 0){ type_txt = child.content_type; }
				else { type_txt = child.file_extension; }
			}

			TreeIter iter;
			dir_store.append(out iter);
			dir_store.set(iter, 0, child.file_name, -1);
			dir_store.set(iter, 1, size_txt, -1);
			dir_store.set(iter, 2, type_txt, -1);
			shown++;
		}

		if (children.size > shown){
			lbl_dir_info.label = _("Showing %d of %d items").printf(shown, children.size);
		}
		else{
			lbl_dir_info.label = _("%d item(s)").printf(shown);
		}

		set_page("dir");
	}

	private void show_unsupported(FileItem item){
		lbl_unsupported.label = _("No preview available for this file type");
		set_page("unsupported");
	}

	private void set_page(string page_name){
		current_page = page_name;
		stack.set_visible_child_name(page_name);
	}

	/* Shows the page chosen by the last show_item() call. Must be called after
	 * show_all() because Gtk.Stack resets to its first child when shown. */
	public void apply_page(){
		stack.set_visible_child_name(current_page);
	}
}
