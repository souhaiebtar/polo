/*
 * CustomActions.vala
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

/* User-defined context menu actions.
 *
 * Actions are simple .action files (desktop-entry style syntax) stored in
 *   ~/.local/share/polo/actions/*.action
 * and optionally in
 *   /usr/share/polo/actions/*.action
 *
 * Each file defines:
 *   Name=Convert to PDF
 *   Command=libreoffice --headless --convert-to pdf %f
 *   Pattern=*.doc;*.odt        (optional; matches file names, '*' matches all)
 *   Selection=any              (optional: any | single | multiple | directory)
 *   Extensions=doc,odt         (optional alias for Pattern; dot-separated)
 *   Terminal=true              (optional, currently informational)
 *
 * In Command, %f is replaced by the first selected path, %F by all selected
 * paths (space separated, quoted), %d by the current folder. Without a
 * placeholder, the selected paths are appended to the command.
 */

public class CustomAction : GLib.Object{

	public string name = "";
	public string command = "";
	public string pattern = "*";
	public string selection = "any"; // any | single | multiple | directory
	public bool terminal = false;
	public string file_path = "";    // the .action file it came from

	public bool matches(Gee.ArrayList<FileItem> items){

		if (items.size == 0){ return false; }

		switch (selection){
		case "single": if (items.size != 1){ return false; } break;
		case "multiple": if (items.size < 2){ return false; } break;
		case "directory":
			if (!items[0].is_directory){ return false; }
			break;
		default: break;
		}

		if (pattern == "*" || pattern.length == 0){ return true; }

		// any of the selected items matching the pattern makes it applicable
		foreach (var item in items){
			foreach (var p in pattern.split(";")){
				string pat = p.strip();
				if (pat.length == 0){ continue; }
				if (pat.has_prefix(".")){
					// ".ext" or ".ext1;.ext2" style: treat as *ext
					pat = "*" + pat;
				}
				if (PatternMatcher.match_name(pat, item.file_name, false)){ return true; }
			}
		}

		return false;
	}

	public string[] build_command(Gee.ArrayList<FileItem> items, string current_dir){

		string cmd = command;
		string first = items[0].file_path;

		var quoted = new StringBuilder();
		foreach (var item in items){
			if (quoted.len > 0){ quoted.append(" "); }
			quoted.append("'");
			quoted.append(item.file_path.replace("'", "'\\''"));
			quoted.append("'");
		}

		string all = quoted.str;

		if (cmd.contains("%F")){
			cmd = cmd.replace("%F", all);
		}
		else if (cmd.contains("%f")){
			cmd = cmd.replace("%f", first.replace("'", "'\\''"));
		}
		else if (cmd.contains("%d")){
			cmd = cmd.replace("%d", current_dir.replace("'", "'\\''"));
		}
		else{
			cmd = cmd + " " + all;
		}

		// %d can be combined with %f/%F
		cmd = cmd.replace("%d", current_dir.replace("'", "'\\''"));

		string[] argv = { "/bin/sh", "-c", cmd };
		return argv;
	}
}

public class CustomActions : GLib.Object{

	public static Gee.ArrayList<CustomAction> load(){

		var list = new ArrayList<CustomAction>();

		load_from_folder(list, path_combine(Environment.get_user_data_dir(), "polo/actions"));
		load_from_folder(list, "/usr/share/polo/actions");

		list.sort((a, b) => { return strcmp(a.name.down(), b.name.down()); });

		return list;
	}

	private static void load_from_folder(ArrayList<CustomAction> list, string folder){

		if (!dir_exists(folder)){ return; }

		try {
			var dir = File.new_for_path(folder);
			var enumerator = dir.enumerate_children("standard::name,standard::type", FileQueryInfoFlags.NONE);
			FileInfo? info;

			while ((info = enumerator.next_file()) != null){
				string name = info.get_name();
				if (!name.has_suffix(".action")){ continue; }

				var action = parse_file(path_combine(folder, name));
				if (action != null){ list.add(action); }
			}
		}
		catch (Error e){
			log_error(e.message);
		}
	}

	private static CustomAction? parse_file(string path){

		string contents;
		try {
			if (!FileUtils.get_contents(path, out contents)){ return null; }
		}
		catch (Error e){
			return null;
		}

		var action = new CustomAction();
		action.file_path = path;

		foreach (var line in contents.split("\n")){
			string txt = line.strip();
			if ((txt.length == 0) || txt.has_prefix("#") || txt.has_prefix("[")){ continue; }

			int eq = txt.index_of("=");
			if (eq <= 0){ continue; }

			string key = txt.substring(0, eq).strip().down();
			string value = txt.substring(eq + 1, txt.length - eq - 1).strip();

			switch (key){
			case "name": action.name = value; break;
			case "command": action.command = value; break;
			case "pattern": action.pattern = value; break;
			case "extensions":
				// comma/dot-separated extensions
				var pats = new ArrayList<string>();
				foreach (var e in value.split(",")){
					string ext = e.strip();
					if (ext.length == 0){ continue; }
					if (!ext.has_prefix(".")){ ext = "." + ext; }
					pats.add("*" + ext);
				}
				action.pattern = string.joinv(";", pats.to_array());
				break;
			case "selection": action.selection = value.down(); break;
			case "terminal": action.terminal = (value.down() == "true"); break;
			}
		}

		if ((action.name.length == 0) || (action.command.length == 0)){ return null; }

		return action;
	}
}
