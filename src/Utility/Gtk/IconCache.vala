
/*
 * IconCache.vala
 *
 * Copyright 2012-18 Tony George <teejeetech@gmail.com>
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

using TeeJee.Logging;

public class IconCache : GLib.Object {
	
	public Gtk.TreeStore model = null;
	public FileItem file_item = null;

	/* The cache map is created lazily and guarded by a mutex: a static field
	 * with an initializer on a GLib.Object class is only built by
	 * class_init(), which never runs when the class is only used through its
	 * static methods - the map would stay NULL and every access would trip
	 * Gee's assertions (and corrupt the heap). */
	private static Gee.HashMap<string,Gdk.Pixbuf>? _cache = null;
	private static Mutex mutex_cache = Mutex();
	private static bool enabled = true;

	public static unowned Gee.HashMap<string,Gdk.Pixbuf> get_cache(){
		if (_cache == null){
			mutex_cache.lock();
			if (_cache == null){ _cache = new Gee.HashMap<string,Gdk.Pixbuf>(); }
			mutex_cache.unlock();
		}
		return _cache;
	}

	private static void reset_cache(){
		mutex_cache.lock();
		_cache = new Gee.HashMap<string,Gdk.Pixbuf>();
		mutex_cache.unlock();
	}

	public static void add(string key, Gdk.Pixbuf pixbuf){

		if (!enabled){ return; }

		if (!get_cache().has_key(key)){
			get_cache()[key] = pixbuf;
		}
	}

	public static Gdk.Pixbuf? lookup(string key){

		if (!enabled){ return null; }
		
		if (get_cache().has_key(key)){
			//log_debug("in cache: %s".printf(key));
			return get_cache()[key];
		}
		else{
			//log_debug("not in cache: %s".printf(key));
		}

		return null;
	}


	public static void add_icon_fileitem(Gdk.Pixbuf pixbuf, string file_path, DateTime? changed, int icon_size,
		bool load_thumbnail, bool add_transparency, bool add_emblems){

		if (!enabled){ return; }

		string key = icon_key_fileitem(file_path, changed, icon_size, load_thumbnail, add_transparency, add_emblems);
		add(key, pixbuf);
	}

	public static Gdk.Pixbuf? lookup_icon_fileitem(string file_path, DateTime? changed, int icon_size,
		bool load_thumbnail, bool add_transparency, bool add_emblems){
	
		if (!enabled){ return null; }

		string key = icon_key_fileitem(file_path, changed, icon_size, load_thumbnail, add_transparency, add_emblems);
		return lookup(key);
	}

	public static string icon_key_fileitem(string file_path, DateTime? changed, int icon_size,
		bool load_thumbnail, bool add_transparency, bool add_emblems){

		string txt = "";
		txt += file_path;
		txt += (changed == null) ? "" : changed.to_string();
		txt += icon_size.to_string();
		txt += load_thumbnail ? "1" : "0";
		txt += add_transparency ? "1" : "0";
		txt += add_emblems ? "1" : "0";
		return txt;
	}
	
	public static void enable(){
		enabled = true;
		reset_cache();
	}

	public static void disable(){
		enabled = false;
		reset_cache();
	}
}



