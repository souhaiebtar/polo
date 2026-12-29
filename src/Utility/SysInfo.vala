
/*
 * SysInfo.vala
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
using TeeJee.FileSystem;
using TeeJee.ProcessHelper;

public class SysInfo : GLib.Object {

	public int arch = 64;
	public int mem_total_mb = 0;
	public string hostname = "";
	public int cpu_cores = 1;
	
	public SysInfo(){
		query();
	}

	public void query(){
		query_arch();
		query_cpu_cores();
		query_host_name();
		query_memory();
		print();
	}

	public void query_arch(){

		Posix.utsname info = new Posix.utsname();
		string machine = (info.machine != null) ? info.machine : "";

		if (machine.down() == "x86_64"){
			arch = 64;
		}
		else{
			arch = 32;
		}
	}
	
	public void query_cpu_cores(){

		uint cores = get_num_processors();
		cpu_cores = (cores > 0) ? (int) cores : 1;
	}

	public void query_host_name(){		

		hostname = GLib.Environment.get_host_name();
	}

	public void query_memory(){

		var txt = file_read("/proc/meminfo");
		mem_total_mb = 0;
		if (txt != null){
			foreach(string line in txt.split("\n")){
				if (line.has_prefix("MemTotal:")){
					foreach(string part in line.split(" ")){
						if (part.strip().length > 0 && part.strip().down() != "memtotal:"){
							mem_total_mb = (int) (int64.parse(part.strip()) / 1024);
							break;
						}
					}
					break;
				}
			}
		}
	}

	public void print(){
		log_msg("Architecture: %d-bit".printf(arch));
		log_msg("Host Name: %s".printf(hostname));
		log_msg("CPU Cores: %d".printf(cpu_cores));
		log_msg("RAM: %d MB".printf(mem_total_mb));
	}
}

