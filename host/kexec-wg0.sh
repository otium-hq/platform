# Carry Hoppy wg0's key into the installer: host/'s key file, or the inline key in Debian's wg-quick conf
mkdir -p wireguard
if test -e /etc/wireguard/wg0.key; then
  cp /etc/wireguard/wg0.key wireguard/
elif test -e /etc/wireguard/wg0.conf; then
  sed -n 's/^PrivateKey *= *//p' /etc/wireguard/wg0.conf > wireguard/wg0.key
fi
