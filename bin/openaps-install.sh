#!/usr/bin/env bash
set -e

configure_archived_debian_repos() {
    if grep 'PRETTY_NAME="Debian GNU/Linux 9 (stretch)"' /etc/os-release >/dev/null 2>&1; then
        cat >/etc/apt/apt.conf.d/99stretch-archive <<'EOF'
Acquire::Check-Valid-Until "false";
Acquire::AllowInsecureRepositories "true";
Acquire::AllowDowngradeToInsecureRepositories "true";
APT::Get::AllowUnauthenticated "true";
EOF
        cat >/etc/apt/sources.list <<'EOF'
deb [trusted=yes] http://archive.debian.org/debian stretch main contrib non-free
deb [trusted=yes] http://archive.debian.org/debian-security stretch/updates main contrib non-free
EOF
        if [ -d /etc/apt/sources.list.d ]; then
            find /etc/apt/sources.list.d -type f -name '*.list' -exec sed -i \
                -e '/deb\.debian\.org/d' \
                -e '/security\.debian\.org/d' \
                -e '/stretch-updates/d' \
                -e '/stretch-proposed-updates/d' \
                {} +
        fi
    fi
}

BRANCH=${1:-dev}
read -p "Enter your rig's new hostname (this will be your rig's \"name\" in the future, so make sure to write it down): " -r
myrighostname=$REPLY

# Set hostname using hostnamectl if available (modern systemd systems), otherwise edit /etc/hostname directly
if command -v hostnamectl &> /dev/null; then
    hostnamectl set-hostname "$myrighostname"
else
    echo "$myrighostname" > /etc/hostname
fi

# Update /etc/hosts
sed -i "s/localhost\( jubilinux\)\?$/localhost $myrighostname/" /etc/hosts
sed -i "s/127\.0\.1\.1.*$/127.0.1.1       $myrighostname/" /etc/hosts

# if passwords are old, force them to be changed at next login
passwd -S root 2>/dev/null | grep 20[01][0-6] && passwd -e root
# automatically expire edison account if its password is not changed in 3 days
passwd -S edison 2>/dev/null | grep 20[01][0-6] && passwd -e edison -i 3

# Password checking for Raspbian/Raspberry Pi OS
# Check for issue.txt in both old (/boot/issue.txt) and new (/boot/firmware/issue.txt) locations
ISSUE_FILE=""
if test -f /boot/firmware/issue.txt; then
    ISSUE_FILE="/boot/firmware/issue.txt"
elif test -f /boot/issue.txt; then
    ISSUE_FILE="/boot/issue.txt"
fi

# Detect Raspberry Pi by checking os-release, device-tree model, or presence of issue.txt
IS_RASPI=0
if test -f /etc/os-release && grep -q -E 'Raspbian|Raspberry Pi' /etc/os-release; then
    IS_RASPI=1
elif test -f /proc/device-tree/model && grep -q -i 'Raspberry Pi' /proc/device-tree/model 2>/dev/null; then
    IS_RASPI=1
elif test -n "$ISSUE_FILE"; then
    IS_RASPI=1
fi

if [ "$IS_RASPI" -eq 1 ] && [ -n "$ISSUE_FILE" ]; then
    # Extract date from issue.txt in YYYY-MM-DD format
    BUILD_DATE=$(awk -F'[ -]' '/Raspberry/ {printf "%s-%s-%s\n", $4, $5, $6; exit}' "$ISSUE_FILE")
    if [ -n "$BUILD_DATE" ]; then
        # Check root password
        ROOT_PASSWD_DATE=$(passwd -S root 2>/dev/null | awk '{print $3}')
        if [[ "$BUILD_DATE" == "$ROOT_PASSWD_DATE" ]]; then
            # Password of 'root' user has the same date as the reference build date. Change it.
            passwdPrompt=1
            echo "Please select a secure password for ssh logins to your rig (same password for multiple accounts is fine):"
            echo 'For the "root" account:'
            passwd root
        fi

        # Check pi password if pi user exists
        if id -u pi &>/dev/null; then
            PI_PASSWD_DATE=$(passwd -S pi 2>/dev/null | awk '{print $3}')
            if [[ "$BUILD_DATE" == "$PI_PASSWD_DATE" ]]; then
                # Password of 'pi' user has the same date as the reference build date. Change it.
                # If we haven't already prompted with the following text, display it.
                test ${passwdPrompt:-0} -ne 1 &&
                    echo "Please select a secure password for ssh logins to your rig (same password for multiple accounts is fine):"
                echo 'For the "pi" account:'
                passwd pi
            fi
        fi
    fi
    unset passwdPrompt BUILD_DATE ROOT_PASSWD_DATE PI_PASSWD_DATE
fi

# set timezone
dpkg-reconfigure tzdata

# Workaround for Jubilinux v0.2.0 (Debian Jessie) migration to LTS
if cat /etc/os-release | grep 'PRETTY_NAME="Debian GNU/Linux 8 (jessie)"' &> /dev/null; then
    # Disable valid-until check for archived Debian repos (expired certs)
    echo "Acquire::Check-Valid-Until false;" | tee -a /etc/apt/apt.conf.d/10-nocheckvalid
    # Replace apt sources.list with archive.debian.org locations
    echo -e "deb http://security.debian.org/ jessie/updates main\n#deb-src http://security.debian.org/ jessie/updates main\n\ndeb http://archive.debian.org/debian/ jessie-backports main\n#deb-src http://archive.debian.org/debian/ jessie-backports main\n\ndeb http://archive.debian.org/debian/ jessie main contrib non-free\n#deb-src http://archive.debian.org/debian/ jessie main contrib non-free" > /etc/apt/sources.list
    echo "Please consider upgrading your rig to Jubilinux 0.3.0 (Debian Stretch)!"
    echo "Jubilinux 0.2.0, based on Debian Jessie, is no longer receiving security or software updates!"
fi

# Workaround for Debian Stretch migration to LTS
if cat /etc/os-release | grep 'PRETTY_NAME="Debian GNU/Linux 9 (stretch)"' &> /dev/null; then
    configure_archived_debian_repos
fi

apt-get update && apt-get -o Dpkg::Options::="--force-confdef" -y dist-upgrade && apt-get -y autoremove
apt-get update && apt-get install -y sudo strace tcpdump screen acpid vim locate ntpdate ntp
#check if edison user exists before trying to add it to groups

grep "PermitRootLogin yes" /etc/ssh/sshd_config || echo "PermitRootLogin yes" >>/etc/ssh/sshd_config

if  getent passwd edison > /dev/null; then
  echo "Adding edison to sudo users"
  adduser edison sudo
  echo "Adding edison to dialout users"
  adduser edison dialout
 # else
  # echo "User edison does not exist. Apparently, you are runnning a non-edison setup."
fi

sed -i "s/daily/hourly/g" /etc/logrotate.conf
sed -i "s/#compress/compress/g" /etc/logrotate.conf

curl -s https://raw.githubusercontent.com/lukaszarczynski/oref0/$BRANCH/bin/openaps-packages.sh | bash -
mkdir -p ~/src; cd ~/src && ls -d oref0 && (cd oref0 && git checkout $BRANCH && git pull) || git clone https://github.com/lukaszarczynski/oref0.git -b $BRANCH
echo "Press Enter to run oref0-setup with the current release ($BRANCH branch) of oref0,"
read -p "or press ctrl-c to cancel. " -r
cd && ~/src/oref0/bin/oref0-setup.sh
