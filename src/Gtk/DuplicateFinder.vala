/*
 * DuplicateFinder.vala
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

/* The duplicate finding algorithm, independent of the GTK view.
 *
 * Files are grouped by size first: a size that occurs once cannot be a
 * duplicate, so those files are never read. The remaining candidates are
 * checksummed and files with the same digest form a duplicate group. Within
 * each group the files are sorted by path; the first one is the "keeper" and
 * the rest are the copies that can be removed. */

public class DuplicateFileGroup : GLib.Object{
	public string digest = "";
	public Gee.ArrayList<string> paths = new Gee.ArrayList<string>();
	public int64 size = 0;
}

public delegate string? DuplicateHashFunc(string path);

public class DuplicateFinder : GLib.Object{

	/* Groups files (path + size) into duplicate groups. 'hash_func' is called
	 * only for files whose size is shared; returning null marks the file as
	 * unreadable (for example when the search is cancelled). */

	public static Gee.ArrayList<DuplicateFileGroup> find(
		Gee.ArrayList<string> paths,
		Gee.ArrayList<int64?> sizes,
		DuplicateHashFunc? hash_func,
		out int candidates_count){

		var groups = new Gee.ArrayList<DuplicateFileGroup>();

		// 1. candidates: sizes shared by two or more files
		var by_size = new HashMap<string, ArrayList<int>>();

		for (int i = 0; i < paths.size; i++){
			int64 size = (sizes[i] != null) ? sizes[i] : 0;
			string key = size.to_string();
			if (!by_size.has_key(key)){ by_size[key] = new ArrayList<int>(); }
			by_size[key].add(i);
		}

		var candidates = new ArrayList<int>();
		foreach (var list in by_size.values){
			if (list.size > 1){
				foreach (int index in list){ candidates.add(index); }
			}
		}

		candidates_count = candidates.size;

		// 2. confirm by content: only files in a size group are read
		var by_digest = new HashMap<string, ArrayList<int>>();

		foreach (int index in candidates){
			string? digest = (hash_func != null) ? hash_func(paths[index]) : "";
			if (digest == null){ continue; } // unreadable file or cancelled

			if (!by_digest.has_key(digest)){ by_digest[digest] = new ArrayList<int>(); }
			by_digest[digest].add(index);
		}

		// 3. groups of two or more
		var iter = by_digest.map_iterator();
		while (iter.next()){
			string digest = iter.get_key();
			var list = iter.get_value();

			if (list.size < 2){ continue; }

			var group = new DuplicateFileGroup();
			group.digest = digest;
			group.size = (sizes[list[0]] != null) ? sizes[list[0]] : 0;

			var member_paths = new ArrayList<string>();
			foreach (int index in list){ member_paths.add(paths[index]); }
			member_paths.sort((a, b) => { return strcmp(a, b); });
			foreach (string p in member_paths){ group.paths.add(p); }

			groups.add(group);
		}

		// stable order by first member path
		groups.sort((a, b) => { return strcmp(a.paths[0], b.paths[0]); });

		return groups;
	}
}
