/*
 * FileItemVirtual.vala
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

using GLib;
using Gee;

using TeeJee.Logging;
using TeeJee.FileSystem;
using TeeJee.ProcessHelper;
using TeeJee.System;
using TeeJee.Misc;

/* A virtual folder whose contents come from a list instead of the filesystem:
 *
 *   polo://recent/     recently opened paths (stored by the app)
 *   polo://starred/    paths the user starred
 *   polo://search/<id> results of a saved content/name search
 *
 * The children are real FileItem objects pointing at real paths, so all the
 * usual actions (open, copy, properties, quick look) work on them. The folder
 * itself is read-only: creating, pasting or renaming inside it is disabled. */

public class FileItemVirtual : FileItem {

	public string virtual_kind = "";   // recent | starred | search | search_adhoc
	public string virtual_id = "";     // saved search id (for search)
	public string search_root = "";
	public string search_pattern = "";
	public bool search_content = false;

	public FileItemVirtual(string kind, string id = ""){

		virtual_kind = kind;
		virtual_id = id;

		string uri = "polo://%s/".printf(kind);
		if (id.length > 0){ uri += id; }

		file_uri = uri;
		file_uri_scheme = "polo";
		file_type = FileType.DIRECTORY;
		file_path = "";

		display_name = uri_title(kind);
		_display_path = uri;
	}

	/* One-off search results (not saved): only lives for this view. */

	public static FileItemVirtual for_search(string root, string pattern, bool content){

		var item = new FileItemVirtual("search_adhoc", "");
		item.search_root = root;
		item.search_pattern = pattern;
		item.search_content = content;
		item.display_name = "%s: %s".printf(_("Search"), pattern);
		item._display_path = "polo://search/adhoc";
		return item;
	}

	private static string uri_title(string kind){
		switch (kind){
		case "recent": return _("Recent");
		case "starred": return _("Starred");
		case "search": return _("Search Results");
		default: return kind;
		}
	}

	public override void query_file_info() {
		// virtual: nothing to stat
		file_type = FileType.DIRECTORY;
		can_read = true;
	}

	public override void query_children(int depth, bool follow_symlinks) {

		if (query_children_running) { return; }
		if (query_children_aborted) { return; }

		query_children_running = true;

		this.children.clear();

		var paths = new ArrayList<string>();

		switch (virtual_kind){
		case "recent":
			paths = App.recent_paths;
			break;
		case "starred":
			paths = App.starred_paths;
			break;
		case "search":
			paths = App.run_saved_search(virtual_id);
			break;
		case "search_adhoc":
			paths = App.search_files(search_root, search_pattern, search_content);
			break;
		default:
			break;
		}

		foreach (string path in paths){
			if (query_children_aborted) { break; }
			if (!file_exists(path)){ continue; }

			var child = this.add_child_from_disk(path, 0);
			if (child != null){
				child.parent = this;
			}
		}

		children_queried = true;
		query_children_running = false;
	}
}
