#!/usr/bin/env python3
"""Bluetooth Layer v4 — external layer app. Mint/GNOME Settings use nahi hoga.
App ke andar hi Bluetooth ON/OFF toggle hai. ON dabate hi auto-trial engine
(S1 clean slate -> S2 no-suspend) controller ko zinda karta hai.
Device ke naam pe click = pair+trust+connect+autoconnect, automatic.
"""
import os, subprocess, sys, threading, tkinter as tk
from tkinter import ttk, messagebox, scrolledtext

BASE = os.path.dirname(os.path.abspath(__file__))
def find(name):
    for cand in [os.path.join(BASE, name), os.path.join(BASE, "usr", "bin", name),
                 f"/usr/local/bin/{name}"]:
        if os.path.exists(cand): return cand
    return os.path.join(BASE, name)

LAYER = find("bluetooth-layer.sh")
AUTOCONNECT = find("bluetooth-autoconnect.py")
sys.path.insert(0, os.path.dirname(AUTOCONNECT))
try:
    import importlib.util
    spec = importlib.util.spec_from_file_location("autoconnect", AUTOCONNECT)
    ac = importlib.util.module_from_spec(spec); spec.loader.exec_module(ac)
except Exception:
    ac = None

def run_cmd(cmd, use_pkexec=False):
    if use_pkexec and os.geteuid() != 0:
        cmd = ["pkexec"] + cmd
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=1800)
        return p.returncode, (p.stdout or "") + (p.stderr or "")
    except (FileNotFoundError, subprocess.TimeoutExpired) as e:
        return 1, f"{e}\n"

class App(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title("Bluetooth Layer — Mint ke upar, Settings ke bina")
        self.geometry("840x720"); self.configure(bg="#1a1d23")
        style = ttk.Style(self)
        try: style.theme_use("clam")
        except Exception: pass
        style.configure("TButton", padding=8, font=("sans-serif", 10))
        style.configure("Big.TButton", padding=14, font=("sans-serif", 13, "bold"))
        style.configure("Dev.TButton", padding=10, font=("sans-serif", 11), anchor="w")
        tk.Label(self, text="🔷 Bluetooth Layer", bg="#1a1d23", fg="#4fc3f7",
                 font=("sans-serif", 16, "bold")).pack(pady=(12, 2))
        tk.Label(self, text="Mint/GNOME Settings me jaane ki zaroorat nahi — Bluetooth yahin se chalega",
                 bg="#1a1d23", fg="#aaaaaa").pack()
        self.status = tk.Label(self, text="Status check kar raha hoon…", bg="#1a1d23",
                               fg="#ffca28", font=("sans-serif", 11, "bold"))
        self.status.pack(pady=6)
        # App ke andar hi toggle — Settings wala toggle dead controller pe on nahi hota
        tog = tk.Frame(self, bg="#1a1d23"); tog.pack(pady=4)
        ttk.Button(tog, text="🟢  Bluetooth ON Karo", style="Big.TButton",
                   command=lambda: self.run([LAYER, "--on"], True)).pack(side="left", padx=6)
        ttk.Button(tog, text="⚪ OFF", command=lambda: self.run([LAYER, "--off"], False)).pack(side="left", padx=6)
        ttk.Button(self, text="🚀  Install Layer — kernel 5.15 hi rahega (phir REBOOT)",
                   style="Big.TButton", command=self.install).pack(fill="x", padx=16, pady=6)
        hdr = tk.Frame(self, bg="#1a1d23"); hdr.pack(fill="x", padx=16, pady=(8, 2))
        tk.Label(hdr, text="📶 Devices — naam pe click karo, automatic connect:",
                 bg="#1a1d23", fg="#e8e8e8", font=("sans-serif", 11, "bold")).pack(side="left")
        ttk.Button(hdr, text="🔍 Scan / Refresh", command=self.scan).pack(side="right")
        self.dev_frame = tk.Frame(self, bg="#111318"); self.dev_frame.pack(fill="x", padx=16, pady=4)
        tk.Label(self.dev_frame, text="Bluetooth ON karke Scan dabao, naam yahan button ban ke aayenge…",
                 bg="#111318", fg="#aaaaaa").pack(pady=8)
        row = tk.Frame(self, bg="#1a1d23"); row.pack(pady=4)
        ttk.Button(row, text="🔍 Status / Diagnose", command=lambda: self.run([LAYER, "--status"], False)).pack(side="left", padx=4)
        ttk.Button(row, text="🔄 Reboot PC", command=self.reboot).pack(side="left", padx=4)
        tk.Label(self, text="Log:", bg="#1a1d23", fg="#e8e8e8").pack(anchor="w", padx=16)
        self.log = scrolledtext.ScrolledText(self, height=11, bg="#111318", fg="#d0ffd0",
                                             font=("monospace", 10), wrap="word")
        self.log.pack(fill="both", expand=True, padx=16, pady=(0, 12))
        self.log.insert("end", "Order: 1) Install Layer (5.15)  2) REBOOT  3) Bluetooth ON  4) Scan  5) Naam pe click\n"
                               "Settings wala toggle bhool jao — wo sirf switch hai, engine ye app hai.\n\n")
        self.after(500, self.refresh_status); self.after(1000, self.show_paired)

    def append(self, text):
        self.log.insert("end", text); self.log.see("end"); self.update_idletasks()

    def run(self, cmd, use_pkexec):
        def work():
            self.append(f"\n$ {' '.join(cmd)}\n")
            rc, out = run_cmd(cmd, use_pkexec)
            self.append(out); self.append(f"\n[exit: {rc}]\n")
            self.refresh_status()
        threading.Thread(target=work, daemon=True).start()

    def install(self):
        if messagebox.askyesno("Install Layer",
            "Layer + autoconnect install hoga, kernel 5.15 hi rahega, upgrade nahi hoga.\nPassword puchega, phir REBOOT karna padega.\n"
            "Uske baad Bluetooth is app se chalega, Settings se nahi. Continue?"):
            self.run([LAYER, "--install"], True)

    def reboot(self):
        if messagebox.askyesno("Reboot", "PC reboot karoon?"):
            run_cmd(["pkexec", "systemctl", "reboot"])

    def refresh_status(self):
        def work():
            _, out = run_cmd(["bluetoothctl", "show"])
            _, kver = run_cmd(["uname", "-r"])
            if "No default controller" in out:
                msg, col = f"❌ Controller dead hai (kernel {kver.strip()}) — Install Layer, REBOOT, phir ON dabao", "#ff6b6b"
            elif "Powered: yes" in out:
                msg, col = f"✅ Bluetooth ON hai (kernel {kver.strip()}) — naam pe click karo", "#69f0ae"
            elif "Controller" in out:
                msg, col = f"⚠ Controller hai, power OFF hai — upar ON dabao", "#ffca28"
            else:
                msg, col = "⚠ Status unclear", "#ffca28"
            self.after(0, lambda: self.status.config(text=msg, fg=col))
        threading.Thread(target=work, daemon=True).start()

    def show_paired(self):
        def work():
            _, out = run_cmd(["bluetoothctl", "devices", "Paired"])
            devs = ac.parse_devices(out) if ac else []
            if devs: self.after(0, lambda: self.render(devs, paired=True))
        threading.Thread(target=work, daemon=True).start()

    def scan(self):
        self.append("\nScanning 12s — device pairing mode me rakho…\n")
        def work():
            run_cmd(["bluetoothctl", "power", "on"]); run_cmd(["bluetoothctl", "scan", "on"])
            import time; time.sleep(12); run_cmd(["bluetoothctl", "scan", "off"])
            _, out = run_cmd(["bluetoothctl", "devices"])
            devs = ac.parse_devices(out) if ac else []
            devs.sort(key=lambda d: (d[1] == d[0], d[1].lower()))
            self.after(0, lambda: self.render(devs))
            self.append(f"{len(devs)} device mile — naam pe click karo.\n")
        threading.Thread(target=work, daemon=True).start()

    def render(self, devs, paired=False):
        for w in self.dev_frame.winfo_children(): w.destroy()
        if not devs:
            tk.Label(self.dev_frame, text="Koi device nahi mila — Bluetooth ON hai? Device pairing mode me hai?",
                     bg="#111318", fg="#ffb0b0").pack(pady=8); return
        for mac, name in devs[:12]:
            ttk.Button(self.dev_frame, text=f"🔊  {name}" + ("   (paired)" if paired else ""),
                       style="Dev.TButton",
                       command=lambda m=mac, n=name: self.click(m, n)).pack(fill="x", padx=8, pady=3)

    def click(self, mac, name):
        self.append(f"\n👆 Click: {name} — automatic connect…\n")
        def work():
            ok = ac.connect_device(mac, name) if ac else False
            if ok:
                self.after(0, lambda: messagebox.showinfo("Connected",
                    f"{name} connect ho gaya! Ab ye hamesha autoconnect hoga."))
            else:
                self.after(0, lambda: messagebox.showwarning("Connect nahi hua",
                    "Device on + pairing mode + paas me rakho, naam pe dobara click karo."))
            self.refresh_status(); self.show_paired()
        threading.Thread(target=work, daemon=True).start()

if __name__ == "__main__":
    if not os.path.exists(LAYER):
        messagebox.showerror("Script nahi mila", LAYER); sys.exit(1)
    App().mainloop()
