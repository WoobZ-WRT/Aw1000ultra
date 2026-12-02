#!/bin/sh

MODE="$1"
LICENSE_INPUT="$2"

# ==========================================================
# MODE PRO: INSTALASI PACKET LB PRO BERLISENSI
# ==========================================================
if [ "$MODE" = "pro" ]; then
    SECRET_SALT="WoobZ_PRO"
    LICENSE_KEY=$(echo "$LICENSE_INPUT" | tr -d ' \r\n' | tr 'a-f' 'A-F')

    if [ -z "$LICENSE_KEY" ]; then
        echo "ERROR: License Key wajib diisi sebelum menginstal Packet LB PRO!"
        exit 1
    fi

    PREFIX=$(echo "$LICENSE_KEY" | cut -d'-' -f1)
    BUYER_ID=$(echo "$LICENSE_KEY" | cut -d'-' -f2)
    USER_SIG=$(echo "$LICENSE_KEY" | cut -d'-' -f3)

    if [ "$PREFIX" != "WBZ" ] || [ -z "$BUYER_ID" ] || [ -z "$USER_SIG" ]; then
        echo "ERROR: Format License Key salah! Gunakan format WBZ-XXXX-XXXXXX."
        exit 1
    fi

    if command -v sha256sum >/dev/null 2>&1; then
        EXPECTED_SIG=$(printf "%s:%s" "$SECRET_SALT" "$BUYER_ID" | sha256sum | cut -c1-6 | tr 'a-f' 'A-F')
    else
        EXPECTED_SIG=$(printf "%s:%s" "$SECRET_SALT" "$BUYER_ID" | md5sum | cut -c1-6 | tr 'a-f' 'A-F')
    fi

    if [ "$USER_SIG" != "$EXPECTED_SIG" ]; then
        echo "ERROR: License Key tidak valid! Hubungi WoobZ-WRT untuk aktivasi."
        exit 1
    fi

    echo "License Valid (ID: $BUYER_ID). Memasang Packet LB PRO..."

    # 1. Instalasi paket mwan3 & luci-app-mwan3
    opkg update >/dev/null 2>&1
    opkg install mwan3 luci-app-mwan3 2>&1

    if ! command -v mwan3 >/dev/null 2>&1; then
        echo "ERROR: Gagal mengunduh paket mwan3. Pastikan modem terhubung ke internet lalu coba lagi."
        exit 1
    fi

    # 2. Pisahkan Port WAN Merah dari br-lan menjadi wan2 (DHCP Client)
    CUR_IFNAME=$(uci -q get network.lan.ifname)
    CUR_PORTS=$(uci -q get network.lan.ports)
    ALL_LAN="$CUR_IFNAME $CUR_PORTS"

    if echo "$ALL_LAN" | grep -qw "eth1"; then
        RED_PORT="eth1"
    elif echo "$ALL_LAN" | grep -qw "wan"; then
        RED_PORT="wan"
    else
        RED_PORT="eth1"
    fi

    if [ -n "$CUR_IFNAME" ]; then
        NEW_IFNAME=$(echo "$CUR_IFNAME" | tr ' ' '\n' | grep -vx "$RED_PORT" | tr '\n' ' ' | sed 's/ *$//')
        [ -n "$NEW_IFNAME" ] && uci set network.lan.ifname="$NEW_IFNAME"
    fi
    uci -q del_list network.lan.ports="$RED_PORT"

    uci -q set network.wan.metric='10'

    uci -q delete network.wan2
    uci set network.wan2='interface'
    uci set network.wan2.proto='dhcp'
    uci set network.wan2.ifname="$RED_PORT"
    uci set network.wan2.metric='20'
    uci commit network

    # 3. Masukkan wan2 ke zona firewall 'wan'
    i=0
    while uci -q get firewall.@zone[$i] >/dev/null 2>&1; do
        if [ "$(uci -q get firewall.@zone[$i].name)" = "wan" ]; then
            uci -q del_list firewall.@zone[$i].network='wan2'
            uci add_list firewall.@zone[$i].network='wan2'
            break
        fi
        i=$((i + 1))
    done
    uci commit firewall

    # 4. Preset /etc/config/mwan3 siap pakai (5G SIM + Port WAN Merah)
    cat << 'EOF' > /etc/config/mwan3
config globals 'globals'
	option mmx_mask '0x3F00'

config interface 'wan'
	option enabled '1'
	option family 'ipv4'
	list track_ip '1.1.1.1'
	list track_ip '8.8.8.8'
	option reliability '1'
	option count '1'
	option timeout '2'
	option interval '5'
	option down '3'
	option up '3'

config interface 'wan2'
	option enabled '1'
	option family 'ipv4'
	list track_ip '1.1.1.1'
	list track_ip '8.8.8.8'
	option reliability '1'
	option count '1'
	option timeout '2'
	option interval '5'
	option down '3'
	option up '3'

config member 'wan_m1_w1'
	option interface 'wan'
	option metric '1'
	option weight '1'

config member 'wan2_m1_w1'
	option interface 'wan2'
	option metric '1'
	option weight '1'

config policy 'balanced'
	list use_member 'wan_m1_w1'
	list use_member 'wan2_m1_w1'
	option last_resort 'unreachable'

config rule 'https_sticky'
	option sticky '1'
	option dest_port '443'
	option proto 'tcp'
	option use_policy 'balanced'

config rule 'default_rule'
	option dest_ip '0.0.0.0/0'
	option proto 'all'
	option use_policy 'balanced'
EOF

    # 5. Permission & Aktivasi Service Load Balance
    chmod 644 /etc/config/mwan3 /etc/config/network /etc/config/firewall
    chmod 755 /etc/init.d/mwan3 /usr/sbin/mwan3 /usr/sbin/mwan3rtmon /usr/sbin/mwan3track 2>/dev/null
    chmod 644 /usr/lib/lua/luci/controller/mwan3.lua \
              /usr/lib/lua/luci/model/cbi/mwan/*.lua \
              /usr/lib/lua/luci/view/mwan/*.htm 2>/dev/null

    /etc/init.d/network reload 2>/dev/null
    /etc/init.d/firewall reload 2>/dev/null
    /etc/init.d/mwan3 enable 2>/dev/null
    /etc/init.d/mwan3 restart 2>/dev/null

    # 6. Simpan penanda lisensi & perbarui versi ke -LB
    echo "$LICENSE_KEY" > /etc/aw1kv2_lb_license
    chmod 600 /etc/aw1kv2_lb_license

    CUR_VER=$(cat /etc/aw1kv2_version 2>/dev/null | tr -d ' \r\n' | sed 's/-LB$//')
    [ -z "$CUR_VER" ] && CUR_VER="1.5.1"
    echo "${CUR_VER}-LB" > /etc/aw1kv2_version
    sync

    rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache/
    (sleep 2 && /etc/init.d/uhttpd restart) </dev/null >/dev/null 2>&1 &

    echo "=========================================="
    echo "  SUCCESS! Packet LB PRO berhasil aktif.  "
    echo "  WAN1: 5G SIM | WAN2: Port WAN Merah.    "
    echo "  LAN : Wi-Fi + Semua Port LAN Kuning.    "
    echo "  Silakan refresh halaman browser Anda.   "
    echo "=========================================="
    exit 0
fi

# ==========================================================
# MODE STANDARD: UPDATE MOD DASAR & UI CHECK UPDATE
# ==========================================================
DOWNLOAD_URL="https://github.com/WoobZ-WRT/Aw1000ultra/releases/latest/download/aw1000_ultra_mod.tar.gz"
rm -f /tmp/update_mod.tar.gz

if command -v curl >/dev/null 2>&1; then
    curl -4 -fsL --retry 3 --retry-delay 2 --connect-timeout 15 -k -o /tmp/update_mod.tar.gz "$DOWNLOAD_URL"
else
    wget -qO /tmp/update_mod.tar.gz -T 20 --no-check-certificate "$DOWNLOAD_URL"
fi

if tar -xzf /tmp/update_mod.tar.gz -C / 2>/dev/null; then
    rm -f /tmp/update_mod.tar.gz
else
    echo "Error: Failed to download or extract the v1.5.1 update package from GitHub."
    rm -f /tmp/update_mod.tar.gz
    exit 1
fi

# Perbarui Controller & View OTA agar mendukung menu Packet LB PRO
cat << 'EOF' > /usr/lib/lua/luci/controller/aw1kv2_update.lua
module("luci.controller.aw1kv2_update", package.seeall)

function index()
    entry({"admin", "system", "Check_Update"}, call("action_update"), _("Check Update"), 90).leaf = true
end

local function fetch_github_release()
    local sys = require "luci.sys"
    local api_url = "https://api.github.com/repos/WoobZ-WRT/Aw1000ultra/releases/latest"
    local raw = sys.exec("wget -qO- -T 10 --no-check-certificate '" .. api_url .. "' 2>/dev/null")
    if raw == "" then
        raw = sys.exec("curl -4 -fsSLk --connect-timeout 10 '" .. api_url .. "' 2>/dev/null")
    end
    if raw == "" then
        return nil, nil, "Failed to connect to GitHub server. Check internet connection."
    end

    local ok, jsonc = pcall(require, "luci.jsonc")
    if ok and jsonc then
        local data = jsonc.parse(raw)
        if data and data.tag_name then
            local ver = tostring(data.tag_name):gsub("^v", ""):gsub("%s+", "")
            local body = tostring(data.body or "")
            return ver, body, nil
        end
    end

    local ver = raw:match('"tag_name"%s*:%s*"v?([^"]+)"')
    local body = raw:match('"body"%s*:%s*"(.-)"%s*[,}]') or ""
    body = body:gsub("\\r\\n", "\n"):gsub("\\n", "\n"):gsub('\\"', '"')
    if not ver or ver == "" then
        return nil, nil, "Unable to parse release information from GitHub."
    end
    return ver, body, nil
end

function action_update()
    local http = require "luci.http"
    local sys = require "luci.sys"
    local fs = require "nixio.fs"

    local local_ver = (fs.readfile("/etc/aw1kv2_version") or "1.5"):gsub("%s+", "")
    local lb_installed = fs.access("/etc/aw1kv2_lb_license") and true or false
    local remote_ver, changelog, error_msg, update_log
    local url_script = "https://github.com/WoobZ-WRT/Aw1000ultra/releases/latest/download/update.sh"

    local do_action = http.formvalue("do_action")

    if do_action == "check" then
        remote_ver, changelog, error_msg = fetch_github_release()

    elseif do_action == "install" then
        update_log = sys.exec("(wget -qO /tmp/aw1kv2_update.sh -T 15 --no-check-certificate '" .. url_script .. "' || curl -4 -fsSLk --connect-timeout 15 -o /tmp/aw1kv2_update.sh '" .. url_script .. "') && chmod +x /tmp/aw1kv2_update.sh && sh /tmp/aw1kv2_update.sh 2>&1; rm -f /tmp/aw1kv2_update.sh")
        local_ver = (fs.readfile("/etc/aw1kv2_version") or local_ver):gsub("%s+", "")
        remote_ver, changelog = fetch_github_release()

    elseif do_action == "install_lb" then
        local license_key = (http.formvalue("license_key") or ""):gsub("%s+", "")
        if license_key == "" then
            error_msg = "Masukkan License Key terlebih dahulu sebelum menginstal Packet LB PRO!"
        elseif not license_key:match("^[A-Za-z0-9%-]+$") then
            error_msg = "Format License Key tidak valid!"
        else
            update_log = sys.exec("(wget -qO /tmp/aw1kv2_update.sh -T 15 --no-check-certificate '" .. url_script .. "' || curl -4 -fsSLk --connect-timeout 15 -o /tmp/aw1kv2_update.sh '" .. url_script .. "') && chmod +x /tmp/aw1kv2_update.sh && sh /tmp/aw1kv2_update.sh pro '" .. license_key .. "' 2>&1; rm -f /tmp/aw1kv2_update.sh")
            lb_installed = fs.access("/etc/aw1kv2_lb_license") and true or false
            if not lb_installed then
                error_msg = "Aktivasi Packet LB PRO gagal. Periksa kembali License Key Anda."
            end
        end
        local_ver = (fs.readfile("/etc/aw1kv2_version") or local_ver):gsub("%s+", "")
        remote_ver, changelog = fetch_github_release()
    end

    luci.template.render("aw1kv2_update", {
        local_ver = local_ver,
        remote_ver = remote_ver,
        changelog = changelog,
        error_msg = error_msg,
        update_log = update_log,
        lb_installed = lb_installed
    })
end
EOF

cat << 'EOF' > /usr/lib/lua/luci/view/aw1kv2_update.htm
<%+header%>
<%
    local fs = require "nixio.fs"
    if lb_installed == nil then
        lb_installed = fs.access("/etc/aw1kv2_lb_license") and true or false
    end
    local local_base = (local_ver or ""):gsub("%-LB$", "")
%>
<style>
    .ota-card {
        max-width: 500px;
        margin: 30px auto;
        background: #ffffff;
        border-radius: 12px;
        box-shadow: 0 8px 24px rgba(0, 0, 0, 0.1);
        padding: 30px;
        text-align: center;
    }
    .ota-card h2 { color: #1e293b; margin-bottom: 5px; }
    .ota-sub { color: #0284c7; font-weight: 600; margin-bottom: 20px; border-bottom: 1px solid #e2e8f0; padding-bottom: 15px; }
    .ver-box { background: #f8fafc; border: 1px solid #cbd5e1; border-radius: 8px; padding: 15px; margin-bottom: 20px; color: #0f172a; }
    .changelog-box { background: #f1f5f9; border-left: 4px solid #0284c7; padding: 12px; text-align: left; font-family: monospace; white-space: pre-wrap; margin-bottom: 20px; font-size: 13px; color: #334155; }
    .log-output { background: #0f172a; color: #38bdf8; padding: 15px; border-radius: 8px; text-align: left; font-family: monospace; font-size: 12px; white-space: pre-wrap; margin-top: 20px; max-height: 250px; overflow-y: auto; }
    .alert-err { background: #fee2e2; color: #991b1b; padding: 12px; border-radius: 6px; margin-bottom: 15px; font-weight: 600; }
    .alert-ok { background: #dcfce7; color: #166534; padding: 12px; border-radius: 6px; margin-bottom: 15px; font-weight: 600; }
    .btn-ota { background: #0284c7; color: #fff; border: none; padding: 13px 20px; border-radius: 6px; font-weight: 600; cursor: pointer; width: 100%; font-size: 14px; }
    .btn-install { background: #16a34a; margin-top: 10px; }
    .lb-box { margin-top: 12px; padding: 14px; border: 1px dashed #d97706; border-radius: 8px; background: #fffbeb; }
    .input-license { width: 100%; box-sizing: border-box; padding: 11px; border: 1px solid #cbd5e1; border-radius: 6px; text-align: center; font-weight: 600; font-size: 13px; letter-spacing: 1px; margin-bottom: 10px; background: #ffffff; color: #0f172a; }
    .btn-lb { background: #d97706; }

    body.dark .ota-card, html.dark .ota-card, .dark-mode .ota-card { background: #1e293b !important; }
    body.dark .ota-card h2, html.dark .ota-card h2, .dark-mode .ota-card h2 { color: #f8fafc !important; }
    body.dark .ota-sub, html.dark .ota-sub, .dark-mode .ota-sub { color: #38bdf8 !important; border-bottom-color: #334155 !important; }
    body.dark .ver-box, html.dark .ver-box, .dark-mode .ver-box { background: #0f172a !important; border-color: #334155 !important; color: #f8fafc !important; }
    body.dark .changelog-box, html.dark .changelog-box, .dark-mode .changelog-box { background: #0f172a !important; color: #cbd5e1 !important; }
    body.dark .alert-err, html.dark .alert-err, .dark-mode .alert-err { background: rgba(153, 27, 27, 0.4) !important; color: #fca5a5 !important; }
    body.dark .alert-ok, html.dark .alert-ok, .dark-mode .alert-ok { background: rgba(22, 101, 52, 0.4) !important; color: #86efac !important; }
    body.dark .lb-box, html.dark .lb-box, .dark-mode .lb-box { background: #0f172a !important; border-color: #d97706 !important; }
    body.dark .input-license, html.dark .input-license, .dark-mode .input-license { background: #1e293b !important; border-color: #475569 !important; color: #f8fafc !important; }
</style>

<div class="ota-card">
    <h2>WoobZ-WRT</h2>
    <div class="ota-sub">Firmware OTA Update</div>

    <div class="ver-box">
        <div>Installed Version: <strong>v<%=local_ver%></strong></div>
        <% if remote_ver and remote_ver ~= "" then %>
            <div style="margin-top:8px;">Latest Version: <strong>v<%=remote_ver%></strong></div>
            <% if not lb_installed then %>
                <div style="margin-top:8px; color:#d97706;">Latest Version Packet LB PRO: <strong>v<%=remote_ver%>-LB</strong></div>
            <% end %>
        <% end %>
    </div>

    <% if error_msg then %>
        <div class="alert-err"><%=error_msg%></div>
    <% end %>

    <% if remote_ver and remote_ver ~= "" then %>
        <% if remote_ver ~= local_base then %>
            <div class="alert-ok">New update available!</div>
            <% if changelog and changelog ~= "" then %>
                <div class="changelog-box"><strong>Changelog:</strong><br><%=changelog%></div>
            <% end %>
            <form method="post" action="<%=url('admin/system/Check_Update')%>">
                <input type="hidden" name="do_action" value="install" />
                <button type="submit" class="btn-ota btn-install">INSTALL UPDATE (v<%=remote_ver%>)</button>
            </form>
        <% else %>
            <div class="alert-ok">Your firmware is up to date.</div>
        <% end %>

        <% if not lb_installed then %>
            <div class="lb-box">
                <form method="post" action="<%=url('admin/system/Check_Update')%>">
                    <input type="hidden" name="do_action" value="install_lb" />
                    <input type="text" name="license_key" class="input-license" placeholder="License Key (WBZ-XXXX-XXXXXX)" required />
                    <button type="submit" class="btn-ota btn-lb">INSTALL PACKET LB PRO</button>
                </form>
            </div>
        <% end %>
    <% end %>

    <form method="post" action="<%=url('admin/system/Check_Update')%>" style="margin-top:10px;">
        <input type="hidden" name="do_action" value="check" />
        <button type="submit" class="btn-ota">CHECK FOR UPDATES</button>
    </form>

    <% if update_log then %>
        <div class="log-output"><%=update_log%></div>
    <% end %>
</div>
<%+footer%>
EOF

chmod 755 /www
chmod -R 755 /www/luci-static

chmod 644 /usr/lib/lua/luci/controller/phone.lua \
          /usr/lib/lua/luci/view/phone.htm \
          /usr/lib/lua/luci/controller/aw1kv2_update.lua \
          /usr/lib/lua/luci/view/aw1kv2_update.htm \
          /www/luci-static/material/cascade.css 2>/dev/null
chmod +x /etc/init.d/slic_autodetect 2>/dev/null
/etc/init.d/slic_autodetect enable 2>/dev/null
/etc/init.d/slic_autodetect restart 2>/dev/null

# aktivasi Data Usage
chmod 755 /usr/bin/datausage_collector.sh /etc/init.d/datausage 2>/dev/null
chmod 644 /etc/datausage/config \
          /usr/lib/lua/luci/controller/datausage.lua \
          /usr/lib/lua/luci/view/admin_status/data_usage_widget.htm \
          /usr/lib/lua/luci/view/admin_status/index.htm 2>/dev/null
/etc/init.d/datausage enable 2>/dev/null
/etc/init.d/datausage start 2>/dev/null

# Update version number and flush to flash
if [ -f /etc/aw1kv2_lb_license ]; then
    echo "Load Balance Pro" > /etc/aw1kv2_version
else
    echo "1.5.1" > /etc/aw1kv2_version
fi
sync

# Clear LuCI cache and restart uhttpd safely after response is sent
rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache/
(sleep 2 && /etc/init.d/uhttpd restart) </dev/null >/dev/null 2>&1 &

echo "=========================================="
echo "  SUCCESS! Updated to v1.5.1.             "
echo "  Please clear cache & refresh browser.   "
echo "=========================================="
exit 0
