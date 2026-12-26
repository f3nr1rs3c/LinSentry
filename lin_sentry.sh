#!/bin/bash
# LinSentry - Linux Privilege Escalation Audit Tool
# Yetkili pentest/red team denetimleri içindir. Hiçbir komut sistemde değişiklik/exploit yapmaz.
# Developed by Sirius - Doğukan ISPIRLI

set -u
VERSION="2.0"
OUTDIR="/tmp/.linsentry_$$"
LOGFILE=""
QUICK=0
NO_COLOR=0

usage() {
    cat <<EOF
LinSentry v$VERSION

Kullanım: $0 [-o dosya] [-q] [-n] [-h]
  -o dosya   Çıktıyı log dosyasına da yaz (renksiz)
  -q         Hızlı mod: find ile yapılan tüm-disk taramaları atlanır
  -n         Renksiz çıktı
  -h         Yardım
EOF
    exit 0
}

while getopts "o:qnh" opt; do
    case $opt in
        o) LOGFILE="$OPTARG" ;;
        q) QUICK=1 ;;
        n) NO_COLOR=1 ;;
        h) usage ;;
        *) usage ;;
    esac
done

if [ -t 1 ] && [ "$NO_COLOR" -eq 0 ]; then
    RED=$(tput setaf 1); GREEN=$(tput setaf 2); YELLOW=$(tput setaf 3)
    BLUE=$(tput setaf 4); CYAN=$(tput setaf 6); BOLD=$(tput bold); RESET=$(tput sgr0)
else
    RED=""; GREEN=""; YELLOW=""; BLUE=""; CYAN=""; BOLD=""; RESET=""
fi

if [ -n "$LOGFILE" ]; then
    exec > >(tee >(sed -r 's/\x1b\[[0-9;]*m//g' >> "$LOGFILE")) 2>&1
fi

mkdir -p "$OUTDIR" 2>/dev/null

banner() {
    echo "${BLUE}${BOLD}"
    echo "==============================================="
    echo "   LinSentry v$VERSION - PrivEsc Audit Tool"
    echo "   $(date)"
    echo "==============================================="
    echo "${RESET}"
}

section() { echo -e "\n${YELLOW}${BOLD}===== $1 =====${RESET}"; }
info()    { echo "${GREEN}[+]${RESET} $1"; }
warn()    { echo "${RED}[!]${RESET} $1"; }
note()    { echo "${CYAN}[*]${RESET} $1"; }
has()     { command -v "$1" >/dev/null 2>&1; }

banner

# --- Sistem / Kernel ---
section "Sistem Bilgisi"
uname -a
cat /etc/os-release 2>/dev/null | grep -E "^(NAME|VERSION)="
echo "Hostname: $(hostname 2>/dev/null)"

section "Kullanıcı ve Grup"
echo "whoami: $(whoami)"
id
note "Diğer kullanıcılar:"
cat /etc/passwd | awk -F: '$3>=1000 && $3<60000 {print "  " $1 " (uid=" $3 ", shell=" $7 ")"}'

section "Sudo Yetkileri"
sudo -l 2>/dev/null || warn "sudo -l bilgisi alınamadı (parola gerekebilir)."
note "GTFOBins ile çapraz kontrol için: https://gtfobins.github.io"

# --- SUID / SGID / Capabilities ---
section "SUID Dosyaları"
if [ "$QUICK" -eq 0 ]; then
    find / -xdev -perm -4000 -type f 2>/dev/null | tee "$OUTDIR/suid_list.txt"
    # Bilinen GTFOBins SUID ikilileri
    COMMON_SUID="nmap vim find bash more less nano cp python python3 perl ruby php awk tar zip 7z gdb man xxd node"
    while read -r bin; do
        name=$(basename "$bin")
        for c in $COMMON_SUID; do
            [ "$name" = "$c" ] && warn "GTFOBins adayı (SUID): $bin"
        done
    done < "$OUTDIR/suid_list.txt"
else
    note "Hızlı modda atlandı (-q)."
fi

section "SGID Dosyaları"
if [ "$QUICK" -eq 0 ]; then
    find / -xdev -perm -2000 -type f 2>/dev/null | tee "$OUTDIR/sgid_list.txt"
else
    note "Hızlı modda atlandı (-q)."
fi

section "Linux Capabilities"
if has getcap; then
    getcap -r / 2>/dev/null | tee "$OUTDIR/capabilities.txt"
    grep -E "cap_setuid|cap_dac_override|cap_sys_admin" "$OUTDIR/capabilities.txt" 2>/dev/null \
        | while read -r line; do warn "Tehlikeli capability: $line"; done
else
    warn "getcap bulunamadı."
fi

# --- Dosya/Dizin yazma izinleri ---
section "World-Writable Dosyalar (üst 50)"
[ "$QUICK" -eq 0 ] && find / -xdev -type f -perm -0002 2>/dev/null | grep -v "^/proc" | head -n 50

section "World-Writable Dizinler (sticky bit yok)"
[ "$QUICK" -eq 0 ] && find / -xdev -type d -perm -0002 ! -perm -1000 2>/dev/null | grep -v "^/proc" | head -n 50

section "/etc Yazılabilir Dosyalar"
find /etc -writable -type f 2>/dev/null

section "Yazılabilir /etc/passwd ve /etc/shadow"
[ -w /etc/passwd ] && warn "/etc/passwd yazılabilir! (uid=0 kullanıcı eklenebilir)"
[ -w /etc/shadow ] && warn "/etc/shadow yazılabilir!"
ls -la /etc/passwd /etc/shadow 2>/dev/null

# --- PATH ---
section "PATH Risk Analizi"
echo "PATH=$PATH"
echo "$PATH" | tr ':' '\n' | while read -r dir; do
    [ -z "$dir" ] && continue
    [ -w "$dir" ] && warn "PATH içinde yazılabilir dizin: $dir"
    [ "$dir" = "." ] && warn "PATH içinde '.' (geçerli dizin) var - dangling PATH riski"
done

# --- Cron / Systemd timer ---
section "Cron Taraması"
ls -la /etc/cron* /var/spool/cron 2>/dev/null
cat /etc/crontab 2>/dev/null | grep -v "^#"
note "Cron scriptlerinde yazılabilir dosya kontrolü:"
for f in /etc/cron.d/* /etc/cron.daily/* /etc/cron.hourly/* /etc/cron.weekly/* /etc/cron.monthly/*; do
    [ -f "$f" ] && [ -w "$f" ] && warn "Yazılabilir cron dosyası: $f"
done

section "Systemd Timers"
has systemctl && systemctl list-timers --all 2>/dev/null | head -n 30

# --- Servisler / Processler ---
section "Root ile Çalışan Processler"
ps aux 2>/dev/null | awk '$1=="root"' | head -n 40

section "Yazılabilir Systemd Servis Dosyaları"
find /etc/systemd/system /lib/systemd/system /usr/lib/systemd/system -writable -type f 2>/dev/null

# --- Container / Sanallaştırma ---
section "Container Göstergeleri"
if [ -f /.dockerenv ] || grep -qa docker /proc/1/cgroup 2>/dev/null; then
    note "Docker container içindeyiz."
fi
if has docker && docker version >/dev/null 2>&1; then
    warn "docker.sock erişimi var → container breakout riski (docker run -v /:/host)."
fi
[ -S /var/run/docker.sock ] && [ -w /var/run/docker.sock ] && warn "docker.sock yazılabilir!"
if getent group lxd 2>/dev/null | grep -q "\b$(whoami)\b"; then
    warn "Kullanıcı lxd grubunda → LXD privesc riski."
fi
if getent group docker 2>/dev/null | grep -q "\b$(whoami)\b"; then
    warn "Kullanıcı docker grubunda → docker privesc riski."
fi

# --- NFS ---
section "NFS Export Kontrolü"
has showmount && showmount -e localhost 2>/dev/null
grep -v "^#" /etc/exports 2>/dev/null | grep -i no_root_squash && warn "no_root_squash tanımlı export var!"

# --- Kernel exploit önerisi (sürüm tespiti, exploit çalıştırılmaz) ---
section "Kernel / Dağıtım Exploit Taraması (yalnızca bilgi)"
KVER=$(uname -r)
note "Kernel: $KVER"
note "linux-exploit-suggester / linPEAS gibi araçlarla çapraz doğrulama önerilir."

# --- Ortam değişkenleri / geçmiş dosyaları ---
section "Ortam Değişkenleri"
env | grep -iE "pass|key|token|secret|credential" && warn "Ortam değişkenlerinde hassas veri olabilir."

section "Kullanıcı Geçmiş Dosyalarında Hassas Veri"
for hf in ~/.bash_history ~/.zsh_history ~/.mysql_history /root/.bash_history; do
    [ -r "$hf" ] && grep -iE "pass(wd|word)?=|ssh |mysql -u|curl .*-u |wget .*--password" "$hf" 2>/dev/null \
        | head -n 10 | while read -r l; do warn "$hf: $l"; done
done

# --- SSH anahtarları ---
section "SSH Anahtar ve Config Taraması"
find / -xdev -name "id_rsa" -o -name "id_dsa" -o -name "id_ecdsa" -o -name "id_ed25519" 2>/dev/null | grep -v "^/proc"
find / -xdev -name "authorized_keys" 2>/dev/null | grep -v "^/proc"
[ -r /etc/ssh/sshd_config ] && grep -E "^PermitRootLogin|^PasswordAuthentication" /etc/ssh/sshd_config

# --- Mount / disk ---
section "Mount Noktaları"
mount 2>/dev/null | grep -vE "^(proc|sys|cgroup|dev|tmpfs|mqueue)"

section "Yazılabilir Blok Cihazları / Disk Partisyonları"
lsblk 2>/dev/null

# --- Ağ ---
section "Ağ Arayüzleri ve Bağlantılar"
ip a 2>/dev/null || ifconfig 2>/dev/null
has ss && ss -tulnp 2>/dev/null | head -n 20

section "ARP / /etc/hosts"
cat /etc/hosts 2>/dev/null

# --- Kullanıcıya özel yazılabilir ikili dosyalar ---
section "Yazılabilir Betik/Binary Çağıran Root Processler"
ps aux 2>/dev/null | awk '$1=="root"' | grep -oE "/[a-zA-Z0-9_./-]+\.(sh|py|pl)" | sort -u | while read -r f; do
    [ -w "$f" ] && warn "Root process yazılabilir script çalıştırıyor: $f"
done

# --- Polkit / sudoers dosyaları ---
section "Sudoers ve Polkit Dosyaları"
ls -la /etc/sudoers.d/ 2>/dev/null
[ -w /etc/sudoers ] && warn "/etc/sudoers yazılabilir!"

echo ""
echo "${BLUE}${BOLD}Audit tamamlandı.${RESET}"
echo "${BLUE}Ham liste dosyaları: $OUTDIR/${RESET}"
[ -n "$LOGFILE" ] && echo "${BLUE}Log: $LOGFILE${RESET}"
