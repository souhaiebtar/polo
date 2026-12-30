/*
 * UndoManager.vala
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

/* Undo / redo for the reversible file operations the file manager performs
 * itself: renames (single and bulk) and moves to trash.
 *
 * Each undo entry stores what is needed to reverse the operation:
 *   rename: pairs of (old path, new path)
 *   trash:  original paths of the trashed items
 *
 * Undo reverses the last entry and pushes it to the redo stack; redo applies
 * it again. The stacks are bounded so memory stays small. */

public enum UndoKind {
	RENAME,
	TRASH
}

public class UndoPair : GLib.Object{
	public string from = "";
	public string to = "";
}

public class UndoAction : GLib.Object{
	public UndoKind kind;
	public string label = "";
	public ArrayList<UndoPair> pairs = new ArrayList<UndoPair>(); // renames
	public ArrayList<string> paths = new ArrayList<string>();      // trash originals
}

public class UndoManager : GLib.Object{

	private const int MAX_STACK = 50;

	private ArrayList<UndoAction> undo_stack = new ArrayList<UndoAction>();
	private ArrayList<UndoAction> redo_stack = new ArrayList<UndoAction>();

	public signal void changed();

	public bool can_undo(){
		return undo_stack.size > 0;
	}

	public bool can_redo(){
		return redo_stack.size > 0;
	}

	public string undo_label(){
		if (undo_stack.size == 0){ return ""; }
		return undo_stack[undo_stack.size - 1].label;
	}

	public string redo_label(){
		if (redo_stack.size == 0){ return ""; }
		return redo_stack[redo_stack.size - 1].label;
	}

	public void clear(){
		undo_stack.clear();
		redo_stack.clear();
		changed();
	}

	public void push(UndoAction action){
		undo_stack.add(action);
		while (undo_stack.size > MAX_STACK){
			undo_stack.remove_at(0);
		}
		redo_stack.clear();
		changed();
	}

	public void push_rename(string from_path, string to_path, string label){

		var action = new UndoAction();
		action.kind = UndoKind.RENAME;
		action.label = label;

		var pair = new UndoPair();
		pair.from = from_path;
		pair.to = to_path;
		action.pairs.add(pair);

		push(action);
	}

	public void push_renames(ArrayList<UndoPair> changed_pairs){
		if (changed_pairs.size == 0){ return; }

		var action = new UndoAction();
		action.kind = UndoKind.RENAME;
		action.label = _("Rename");

		foreach (var p in changed_pairs){ action.pairs.add(p); }

		push(action);
	}

	public void push_trash(ArrayList<string> original_paths){
		if (original_paths.size == 0){ return; }

		var action = new UndoAction();
		action.kind = UndoKind.TRASH;
		action.label = _("Move to Trash");

		foreach (var p in original_paths){ action.paths.add(p); }

		push(action);
	}

	public bool undo(){
		if (undo_stack.size == 0){ return false; }

		var action = undo_stack[undo_stack.size - 1];

		bool ok = false;

		switch (action.kind){
		case UndoKind.RENAME:
			ok = undo_rename(action);
			break;
		case UndoKind.TRASH:
			ok = undo_trash(action);
			break;
		}

		if (ok){
			undo_stack.remove_at(undo_stack.size - 1);
			redo_stack.add(action);
			changed();
		}

		return ok;
	}

	public bool redo(){
		if (redo_stack.size == 0){ return false; }

		var action = redo_stack[redo_stack.size - 1];

		bool ok = false;

		switch (action.kind){
		case UndoKind.RENAME:
			ok = redo_rename(action);
			break;
		case UndoKind.TRASH:
			ok = redo_trash(action);
			break;
		}

		if (ok){
			redo_stack.remove_at(redo_stack.size - 1);
			undo_stack.add(action);
			changed();
		}

		return ok;
	}

	// rename

	private bool undo_rename(UndoAction action){

		// reverse order so chains and swaps unwind safely
		bool all_ok = true;

		for (int i = action.pairs.size - 1; i >= 0; i--){
			var p = action.pairs[i];
			if (!file_or_dir_exists(p.to)){
				all_ok = false;
				continue;
			}
			if (FileUtils.rename(p.to, p.from) != 0){
				log_error("undo rename failed: %s -> %s".printf(p.to, p.from));
				all_ok = false;
			}
		}

		return all_ok;
	}

	private bool redo_rename(UndoAction action){

		// forward order, two phases to allow swaps
		bool all_ok = true;

		var temp = new ArrayList<string>();
		for (int i = 0; i < action.pairs.size; i++){ temp.add(""); }

		for (int i = 0; i < action.pairs.size; i++){
			var p = action.pairs[i];
			if (!file_or_dir_exists(p.from)){
				all_ok = false;
				continue;
			}
			string tmp = path_combine(file_parent(p.from), ".polo-undo-%s.tmp".printf(random_string(10)));
			if (FileUtils.rename(p.from, tmp) != 0){
				all_ok = false;
				continue;
			}
			temp[i] = tmp;
		}

		for (int i = 0; i < action.pairs.size; i++){
			if (temp[i].length == 0){ continue; }
			if (FileUtils.rename(temp[i], action.pairs[i].to) != 0){
				all_ok = false;
			}
		}

		return all_ok;
	}

	// trash

	private bool undo_trash(UndoAction action){

		// refresh the trash list and restore the matching items
		App.trashcan.query_items(true);

		bool all_ok = true;

		var by_original = new HashMap<string, FileItem>();
		foreach (var t in App.trashcan.children.values){
			if (t.trash_original_path.length > 0){
				by_original[t.trash_original_path] = t;
			}
		}

		foreach (var original in action.paths){
			if (!by_original.has_key(original)){
				all_ok = false;
				continue;
			}

			var t = by_original[original];

			// move the data back and remove the .trashinfo file
			string parent = file_parent(original);
			if ((parent.length > 0) && !dir_exists(parent)){
				DirUtils.create_with_parents(parent, 0755);
			}

			if (FileUtils.rename(t.trash_data_file, original) != 0){
				all_ok = false;
				continue;
			}

			if (file_exists(t.trash_info_file)){
				FileUtils.unlink(t.trash_info_file);
			}
		}

		App.trashcan.query_items(true);

		return all_ok;
	}

	private bool redo_trash(UndoAction action){

		bool all_ok = true;

		foreach (var original in action.paths){
			if (!file_exists(original)){
				all_ok = false;
				continue;
			}

			var f = File.new_for_path(original);
			try {
				if (!f.trash(null)){ all_ok = false; }
			}
			catch (Error e){
				log_error(e.message);
				all_ok = false;
			}
		}

		App.trashcan.query_items(true);

		return all_ok;
	}
}
