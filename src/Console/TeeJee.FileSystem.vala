
/*
 * TeeJee.FileSystem.vala
 *
 * Copyright 2016 Tony George <teejeetech@gmail.com>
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
 
namespace TeeJee.FileSystem{

	/* Convenience functions for handling files and directories */

	using TeeJee.Logging;
	using TeeJee.ProcessHelper;
	using TeeJee.Misc;

	/* Caches for string path helpers */
	public class PathCache : GLib.Object {
		public static Gee.HashMap<string,string> basename_cache = new Gee.HashMap<string,string>();
		public static Gee.HashMap<string,string> extension_cache = new Gee.HashMap<string,string>();
		public const int MAX_ENTRIES = 50000;
	}

	public const int64 KB = 1000;
	public const int64 MB = 1000 * KB;
	public const int64 GB = 1000 * MB;
	public const int64 TB = 1000 * GB;
	public const int64 KiB = 1024;
	public const int64 MiB = 1024 * KiB;
	public const int64 GiB = 1024 * MiB;
	public const int64 TiB = 1024 * GiB;
	
	// path helpers ----------------------------
	
	public string file_parent(string file_path){

		if (file_path == null){ return ""; }
		if (file_path.length == 0){ return ""; }

		int end = file_path.length;
		while (end > 1 && file_path[end-1] == '/'){
			end--;
		}
		int idx = -1;
		for (int i = end - 1; i >= 0; i--){
			if (file_path[i] == '/'){ idx = i; break; }
		}
		if (idx < 0){ return ""; }
		if (idx == 0){ return "/"; }
		return file_path.substring(0, idx);
	}

	public string file_basename(string file_path){

		if (file_path == null){ return ""; }
		if (file_path.length == 0){ return ""; }

		if (PathCache.basename_cache.has_key(file_path)){
			return PathCache.basename_cache[file_path];
		}

		int end = file_path.length;
		while (end > 1 && file_path[end-1] == '/'){
			end--;
		}
		string result;
		if (end == 1 && file_path[0] == '/'){
			result = "/";
		}
		else{
			int idx = -1;
			for (int i = end - 1; i >= 0; i--){
				if (file_path[i] == '/'){ idx = i; break; }
			}
			if (idx < 0){
				result = file_path.substring(0, end);
			}
			else{
				result = file_path.substring(idx + 1, end - idx - 1);
			}
		}

		if (PathCache.basename_cache.size > PathCache.MAX_ENTRIES){ PathCache.basename_cache.clear(); }
		PathCache.basename_cache[file_path] = result;
		return result;
	}

	public string file_get_title(string file_path){

		string file_name = file_basename(file_path);
		string ext = file_get_extension(file_path);
		int end = file_name.length - ext.length;
		if (end < 0){ end = 0; }
		return file_name.substring(0, end);
	}

	public string file_get_extension(string file_path){

		if (file_path == null){ return ""; }
		if (PathCache.extension_cache.has_key(file_path)){
			return PathCache.extension_cache[file_path];
		}

		string file_name = file_basename(file_path);

		int idx = -1;
		for (int i = file_name.length - 1; i >= 0; i--){
			if (file_name[i] == '.'){ idx = i; break; }
		}
		if (idx <= 0){
			if (PathCache.extension_cache.size > PathCache.MAX_ENTRIES){ PathCache.extension_cache.clear(); }
			PathCache.extension_cache[file_path] = "";
			return "";
		}

		// 2-part extension like .tar.gz
		int prev = -1;
		for (int i = idx - 1; i >= 0; i--){
			if (file_name[i] == '.'){ prev = i; break; }
		}
		if (prev >= 0){
			string part1 = file_name.substring(prev + 1, idx - prev - 1);
			string part2 = file_name.substring(idx + 1, file_name.length - idx - 1);
			if ((part1.length <= 4) && (part2.length <= 4) && (part1.down() == "tar")){
				string result = "." + file_name.substring(prev + 1, file_name.length - prev - 1);
				if (PathCache.extension_cache.size > PathCache.MAX_ENTRIES){ PathCache.extension_cache.clear(); }
				PathCache.extension_cache[file_path] = result;
				return result;
			}
		}

		string result = "." + file_name.substring(idx + 1, file_name.length - idx - 1);
		if (PathCache.extension_cache.size > PathCache.MAX_ENTRIES){ PathCache.extension_cache.clear(); }
		PathCache.extension_cache[file_path] = result;
		return result;
	}
	public string file_generate_unique_name(string file_path){
		
		string title = file_get_title(file_path);
		string extension = file_get_extension(file_path);
		string location = file_parent(file_path);
		
		string outpath = file_path;
		
		int index = 1;
		while (file_exists(outpath)){
			string new_name = "%s%s%s".printf(title, " (%d)".printf(index++), extension);
			outpath = path_combine(location, new_name);
		}

		return outpath;
	}
	
	public string path_combine(string path1, string path2){
		return GLib.Path.build_path("/", path1, path2);
	}

	public string remove_trailing_slash(string path){
		if (path.has_suffix("/")){
			return path[0:path.length - 1];
		}
		else{
			return path;
		}
	}
	
	// file helpers -----------------------------

	public bool file_exists(string item_path){
		
		/* check if item exists on disk*/

		var item = File.parse_name(item_path);
		return item.query_exists();
	}
	
	public bool file_is_dir(string file_path){

		try {
			var file = File.new_for_path (file_path);
			
			if (file.query_exists()) {

				var info = file.query_info("%s".printf(FileAttribute.STANDARD_TYPE),0); // follow symlinks

				var file_type = info.get_file_type();

				return (file_type == FileType.DIRECTORY);
			}
		}
		catch (Error e) {
	        log_error (e.message);
	    }
	    
		return false;
	}

	public bool file_is_regular(string file_path){

		try {
			var file = File.new_for_path (file_path);
			
			if (file.query_exists()) {

				var info = file.query_info("%s".printf(FileAttribute.STANDARD_TYPE),0); // follow symlinks

				var file_type = info.get_file_type();

				return (file_type == FileType.REGULAR);
			}
		}
		catch (Error e) {
	        log_error (e.message);
	    }
	    
		return false;
	}

	public bool file_is_special(string file_path){

		try {
			var file = File.new_for_path (file_path);
			
			if (file.query_exists()) {

				var info = file.query_info("%s".printf(FileAttribute.STANDARD_TYPE), 0); // follow symlinks

				var file_type = info.get_file_type();

				return (file_type != FileType.REGULAR) && (file_type != FileType.DIRECTORY);
			}
		}
		catch (Error e) {
	        log_error (e.message);
	    }
	    
		return false;
	}

	public bool file_is_symlink(string file_path){

		try {
			var file = File.new_for_path (file_path);
			
			if (file.query_exists()) {

				var info = file.query_info("%s".printf(FileAttribute.STANDARD_TYPE), FileQueryInfoFlags.NOFOLLOW_SYMLINKS); // don't follow symlinks

				var file_type = info.get_file_type();

				return (file_type == FileType.SYMBOLIC_LINK);
			}
		}
		catch (Error e) {
	        log_error (e.message);
	    }
	    
		return false;
	}

	public bool file_delete(string file_path){

		/* Check and delete file */

		try {
			var file = File.new_for_path (file_path);
			if (file.query_exists ()) {
				file.delete ();
			}
			return true;
		} catch (Error e) {
	        log_error (e.message);
	        log_error(_("Failed to delete file") + ": %s".printf(file_path));
	        return false;
	    }
	}

	public int64 file_line_count (string file_path){
		/* Count number of lines in text file */
		string cmd = "wc -l '%s'".printf(escape_single_quote(file_path));
		string std_out, std_err;
		exec_sync(cmd, out std_out, out std_err);
		return long.parse(std_out.split("\t")[0]);
	}

	public string? file_read (string file_path){

		/* Reads text from file */

		string txt;
		size_t size;

		try{
			GLib.FileUtils.get_contents (file_path, out txt, out size);
			return txt;
		}
		catch (Error e){
	        log_error (e.message);
	        log_error(_("Failed to read file") + ": %s".printf(file_path));
	    }

	    return null;
	}

	public bool file_write (string file_path, string contents, bool overwrite_in_place = false){

		/* Write text to file */

		try{

			dir_create(file_parent(file_path));
			
			var file = File.new_for_path (file_path);

			if (file.query_exists() && overwrite_in_place){

				var iostream = file.open_readwrite();
				//int64 fsize = iostream.query_info("%s".printf(FileAttribute.STANDARD_SIZE)).get_size();
				//iostream.seek (0, GLib.SeekType.END);
				iostream.truncate_fn(0);
				//iostream.seek (0, GLib.SeekType.SET);
				var ostream = iostream.output_stream;
				var data_stream = new DataOutputStream(ostream);
				data_stream.put_string(contents);
				data_stream.close();
			}
			else{

				if (file.query_exists()) {
					file.delete();
				}
	
				var file_stream = file.create (FileCreateFlags.REPLACE_DESTINATION);
				var data_stream = new DataOutputStream (file_stream);
				data_stream.put_string (contents);
				data_stream.close();
			}
			
			return true;
		}
		catch (Error e) {
			log_error(e.message);
			return false;
		}
	}

	public bool file_copy (string src_file, string dest_file, bool follow_symlinks){
		
		try{
			var file_src = File.new_for_path(src_file);
			
			if (file_src.query_exists()) {
				
				var file_dest = File.new_for_path (dest_file);

				var flags = FileCopyFlags.OVERWRITE;

				if (!follow_symlinks){
					flags = flags | FileCopyFlags.NOFOLLOW_SYMLINKS;
				}
				
				file_src.copy(file_dest, flags, null, null);
				return true;
			}
		}
		catch(Error e){
	        log_error (e.message);
	        log_error(_("Failed to copy file") + ": '%s', '%s'".printf(src_file, dest_file));
		}

		return false;
	}

	public bool file_move (string src_file, string dest_file, bool follow_symlinks){
		try{
			var file_src = File.new_for_path (src_file);
			
			if (file_src.query_exists()) {
				
				var file_dest = File.new_for_path (dest_file);

				var flags = FileCopyFlags.OVERWRITE;

				if (!follow_symlinks){
					flags = flags | FileCopyFlags.NOFOLLOW_SYMLINKS;
				}
				
				file_src.move(file_dest, flags, null, null);
				return true;
			}
			else{
				log_error(_("File not found") + ": '%s'".printf(src_file));
				return false;
			}
		}
		catch(Error e){
	        log_error (e.message);
	        log_error(_("Failed to move file") + ": '%s', '%s'".printf(src_file, dest_file));
	        return false;
		}
	}
	
	// file info -------------------------------------------

	public int64 file_get_size(string file_path){
		try{
			File file = File.parse_name (file_path);
			if (FileUtils.test(file_path, GLib.FileTest.EXISTS)){
				if (FileUtils.test(file_path, GLib.FileTest.IS_REGULAR)
					&& !FileUtils.test(file_path, GLib.FileTest.IS_SYMLINK)){
					return file.query_info("standard::size",0).get_size();
				}
			}
		}
		catch(Error e){
			log_error (e.message);
		}

		return -1;
	}

	public DateTime file_get_modified_date(string file_path){
		try{
			FileInfo info;
			File file = File.parse_name (file_path);
			if (file.query_exists()) {
				info = file.query_info("%s".printf(FileAttribute.TIME_MODIFIED), 0);
				return (new DateTime.from_timeval_utc(info.get_modification_time())).to_local();
			}
		}
		catch (Error e) {
			log_error (e.message);
		}
		
		return (new DateTime.from_unix_utc(0)); //1970
	}
	
	public string file_get_symlink_target(string file_path){
		try{
			FileInfo info;
			File file = File.parse_name (file_path);
			if (file.query_exists()) {
				info = file.query_info("%s".printf(FileAttribute.STANDARD_SYMLINK_TARGET), 0);
				return info.get_symlink_target();
			}
		}
		catch (Error e) {
			log_error (e.message);
		}
		
		return "";
	}

	// directory helpers -------------------------------------------
	
	public bool dir_exists(string dir_path){

		return file_is_dir(dir_path);
	}
	
	public bool dir_create(string dir_path, bool show_message = false){

		/* Creates a directory along with parents */

		try{
			var dir = File.parse_name (dir_path);
			if (dir.query_exists () == false) {
				dir.make_directory_with_parents (null);
				if (show_message){
					log_msg(_("Created directory") + ": %s".printf(dir_path));
				}
			}
			return true;
		}
		catch (Error e) {
			log_error (e.message);
			log_error(_("Failed to create dir") + ": %s".printf(dir_path));
			return false;
		}
	}

	public bool dir_delete(string dir_path, bool show_message = false){
		
		/* Recursively deletes directory along with contents */
		
		if (!dir_exists(dir_path)){ return true; }
		
		string cmd = "rm -rf";
		
		if (show_message){
			cmd += "v";
		}
		
		cmd += " '%s'".printf(escape_single_quote(dir_path));
		
		int status = Posix.system(cmd);
		return (status == 0);
	}

	public bool chown(string dir_path, string user_name, string group){
		string cmd = "chown %s:%s -R '%s'".printf(user_name, group, escape_single_quote(dir_path));
		log_debug("cmd: %s".printf(cmd));
		int status = exec_sync(cmd, null, null);
		return (status == 0);
	}
	
	// misc --------------------------------------------------

	public string format_file_size (uint64 size, bool binary_units = false, string unit = "", bool show_units = true, int decimals = 1){
			
		int64 unit_k = binary_units ? 1024 : 1000;
		int64 unit_m = binary_units ? 1024 * unit_k : 1000 * unit_k;
		int64 unit_g = binary_units ? 1024 * unit_m : 1000 * unit_m;
		int64 unit_t = binary_units ? 1024 * unit_g : 1000 * unit_g;

		string txt = "";
		
		if ((size > unit_t) && ((unit.length == 0) || (unit == "t"))){
			txt += ("%%'0.%df".printf(decimals)).printf(size / (1.0 * unit_t));
			if (show_units){
				txt += " %sB".printf(binary_units ? "Ti" : "T");
			}
		}
		else if ((size > unit_g) && ((unit.length == 0) || (unit == "g"))){
			txt += ("%%'0.%df".printf(decimals)).printf(size / (1.0 * unit_g));
			if (show_units){
				txt += " %sB".printf(binary_units ? "Gi" : "G");
			}
		}
		else if ((size > unit_m) && ((unit.length == 0) || (unit == "m"))){
			txt += ("%%'0.%df".printf(decimals)).printf(size / (1.0 * unit_m));
			if (show_units){
				txt += " %sB".printf(binary_units ? "Mi" : "M");
			}
		}
		else if ((size > unit_k) && ((unit.length == 0) || (unit == "k"))){
			txt += ("%%'0.%df".printf(decimals)).printf(size / (1.0 * unit_k));
			if (show_units){
				txt += " %sB".printf(binary_units ? "Ki" : "K");
			}
		}
		else{
			txt += "%'0lld".printf(size);
			if (show_units){
				txt += " B";
			}
		}

		return txt;
	}

	public string escape_single_quote(string file_path){
		return file_path.replace("'","'\\''");
	}

	public int chmod (string file, string permission){

		/* Change file permissions */
		string cmd = "chmod %s '%s'".printf(permission, escape_single_quote(file));
		return exec_sync (cmd, null, null);
	}
}
