/*
 * GitHelper.vala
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

/* Git working tree status for the file view.
 *
 * For a folder inside a git repository, runs `git status --porcelain -z`
 * once and maps each changed path to a one letter code (M modified, A added,
 * D deleted, R renamed, ? untracked, U conflict). The map is keyed by the
 * absolute path so the view can look up each row. Results are cached briefly
 * (by folder) to avoid running git on every refresh. */

public class GitHelper : GLib.Object{

	// The maps are created lazily: a static field initializer on a GLib.Object
	// class only runs in class_init, which never happens when only static
	// methods are called (the map would stay NULL).
	private static HashMap<string, string>? _status_map = null;
	private static HashMap<string, string>? _repo_root_cache = null;
	private static string indexed_folder = "";
	private static double indexed_time = 0.0;
	private static Mutex mutex = Mutex();

	private static unowned HashMap<string, string> status_map(){
		if (_status_map == null){ _status_map = new HashMap<string, string>(); }
		return _status_map;
	}

	private static unowned HashMap<string, string> repo_root_cache(){
		if (_repo_root_cache == null){ _repo_root_cache = new HashMap<string, string>(); }
		return _repo_root_cache;
	}

	// avoid spawning git more often than this (seconds)
	private const double CACHE_SECONDS = 5.0;

	public static void reset(){
		mutex.lock();
		status_map().clear();
		repo_root_cache().clear();
		indexed_folder = "";
		indexed_time = 0.0;
		mutex.unlock();
	}

	/* Returns the status letter for a file path, or "" when unchanged/not a repo. */

	public static string get_status(string path){
		mutex.lock();
		string s = "";
		if (status_map().has_key(path)){ s = status_map()[path]; }
		mutex.unlock();
		return s;
	}

	public static string describe(string code){
		switch (code){
		case "M": return "Modified";
		case "A": return "Added";
		case "D": return "Deleted";
		case "R": return "Renamed";
		case "C": return "Copied";
		case "?": return "Untracked";
		case "U": return "Conflict";
		default: return "";
		}
	}

	/* Indexes the git status of the folder (called from the view worker).
	 * Skips work when git is missing, the folder is not in a repository or the
	 * same folder was indexed very recently. */

	public static void index_folder(string folder){

		if ((folder == null) || (folder.length == 0)){ return; }
		if (!cmd_exists("git")){ return; }

		mutex.lock();

		double now = get_monotonic_time() / 1000000.0;

		if ((indexed_folder == folder) && ((now - indexed_time) < CACHE_SECONDS)){
			mutex.unlock();
			return;
		}

		status_map().clear();
		indexed_folder = folder;
		indexed_time = now;

		string root = find_repo_root(folder);

		if (root.length == 0){
			mutex.unlock();
			return;
		}

		string[] argv = { "git", "-C", folder, "status", "--porcelain", "--untracked-files=all" };

		string std_out = "";
		string std_err = "";
		int status = -1;

		try {
			Process.spawn_sync(null, argv, null, SpawnFlags.SEARCH_PATH, null, out std_out, out std_err, out status);
		}
		catch (Error e){
			mutex.unlock();
			return;
		}

		if (status != 0){
			mutex.unlock();
			return;
		}

		/* porcelain lines: "XY PATH" (rename/copy: "XY OLDPATH -> NEWPATH");
		 * --porcelain (without -z) is used because spawn_sync() returns a
		 * NUL-terminated string that would stop at the first record of -z. */
		foreach (string line in std_out.split("\n")){
			if (line.length < 4){ continue; }

			string code = line.substring(0, 2);
			string rest = line.substring(3, line.length - 3);

			if (code.contains("R") || code.contains("C")){
				int arrow = rest.index_of(" -> ");
				if (arrow >= 0){
					rest = rest.substring(arrow + 4, rest.length - arrow - 4);
				}
			}

			string rel = rest.replace("\"", "");

			string full = path_combine(root, rel);

			string letter = status_letter(code);
			if (letter.length == 0){ continue; }

			status_map()[full] = letter;
			status_map()[full + "/"] = letter;
		}

		mutex.unlock();
	}

	private static string status_letter(string code){
		if (code.contains("U")){ return "U"; }
		if (code.contains("?")){ return "?"; }
		if (code.contains("A")){ return "A"; }
		if (code.contains("D")){ return "D"; }
		if (code.contains("R")){ return "R"; }
		if (code.contains("C")){ return "C"; }
		if (code.contains("M") || code.contains("T")){ return "M"; }
		return "";
	}

	private static string find_repo_root(string folder){

		if (repo_root_cache().has_key(folder)){ return repo_root_cache()[folder]; }

		string[] argv = { "git", "-C", folder, "rev-parse", "--show-toplevel" };
		string std_out = "";
		string std_err = "";
		int status = -1;
		string root = "";

		try {
			Process.spawn_sync(null, argv, null, SpawnFlags.SEARCH_PATH, null, out std_out, out std_err, out status);
		}
		catch (Error e){
			status = -1;
		}

		if ((status == 0) && (std_out != null)){
			root = std_out.strip();
		}

		repo_root_cache()[folder] = root;
		return root;
	}
}
