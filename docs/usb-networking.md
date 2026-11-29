# USB-сеть и SSH на nikel (Halium 9)

Всё ниже проверено на устройстве 2026-11-29.

## Итог

```
ПК:       "Ethernet 4"  Remote NDIS based Internet Sharing Device, Up, 426 Mbps
          10.15.19.100/24  (DHCP от телефона)
Телефон:  rndis0  UP  10.15.19.82/24
Ping:     0% потерь, TTL=64
SSH:      ssh phablet@10.15.19.82, вход по ключу, порт 22
```

## Три вещи, без которых не работает

### 1. `CONFIG_USB_XHCI_MTK` и `CONFIG_USB_MTK_DUALMODE`

`scripts/build-halium-kernel.sh` выключает их для nikel:

```sh
for o in USB_XHCI_MTK USB_MTK_DUALMODE MTK_TINYSYS_SCP_SUPPORT; do
    sed -i "s/^CONFIG_$o=y/# CONFIG_$o is not set/" "$DEF"
done
```

Но в рабочем `nikel_defconfig` от burnutec они **включены**. Без них
SSUSB-контроллер не поднимается в device-режиме, и телефон **вообще не
энумерируется** на ПК — ни как adb, ни как неизвестное устройство.

Включены через `config/halium-nikel.fragment` (применяется после defconfig).

### 2. `wceis=1` — иначе gadget отдаёт CDC-ECM

По умолчанию `rndis_function_bind_config()` не трогает дескрипторы, и
устройство представляется как CDC-ECM:

```
compatible IDs: USB\Class_02&SubClass_06&Prot_00
```

В Windows **нет драйвера ECM** — устройство висит с кодом 28
(«Для устройства не установлены драйверы»).

При `wceis=1` дескрипторы переписываются на RNDIS:

```c
/* drivers/usb/gadget/android.c */
if (rndis->wceis) {
    rndis_iad_descriptor.bFunctionClass = USB_CLASS_WIRELESS_CONTROLLER;  /* 0xE0 */
    rndis_iad_descriptor.bFunctionSubClass = 0x01;
    rndis_iad_descriptor.bFunctionProtocol = 0x03;
    ...
}
```

Windows ставит такой класс сама (`C:\Windows\INF\wceisvista.inf` ждёт
`USB\Class_E0&SubClass_01&Prot_03`).

**Порядок важен:** писать `wceis` нужно **до** `enable=1`, потому что
дескрипторы строятся в момент bind.

Путь атрибута: `/sys/class/android_usb/f_rndis/wceis`
(регистрируется в `rndis_function_attributes[]`).

### 3. `ffs` НЕ должен быть в списке функций

Проверено двумя экспериментами с авто-откатом:

```
functions=rndis,ffs  -> rndis0 MISSING, revert
functions=ffs,rndis  -> rndis0 MISSING, revert
functionfs монтируется, ep0 есть
```

`ffs` и `rndis` в этой сборке ядра несовместимы, порядок не помогает.
Используется только `rndis`.

**Цена:** adb по USB в системе недоступен. Для adb нужен TWRP
(там `functions=mtp,ffs` и всё работает).

## Как это реализовано

`twrp-zip/files/usbnet.sh` — супервизор, `Type=simple`, `Restart=always`:

1. ждёт ~20 с, не поднимет ли `usb-moded` RNDIS сам;
2. если нет — `enable=0`, `functions=""`, **`wceis=1`**, `functions=rndis`, `enable=1`;
3. ждёт появления `rndis0`/`usb0`;
4. назначает `10.15.19.82/24`, поднимает интерфейс;
5. запускает `dhcpd` (без него ПК не получит адрес — это выглядит как
   «ПК не реагирует»);
6. супервизит: если netdev пропал 3 проверки подряд — форсирует заново.

Лог: `/var/log/nikel-usb.log`, снимок состояния: `/var/log/nikel-state.log`.

## DHCP

```
/etc/hybris-usb/dhcpd.conf
    subnet 10.15.19.0 netmask 255.255.255.0 {
        range 10.15.19.100 10.15.19.254;
    }
```

ПК получает `.100`. **Если DHCP не сработал** (бывает после смены `functions`),
задать статический адрес:

```powershell
New-NetIPAddress -InterfaceAlias "Ethernet 4" -IPAddress 10.15.19.100 -PrefixLength 24
```

## SSH

Работает обычный `ssh.service` на порту **22**. Порт 8022
(`usb-moded-ssh`) не поднимается.

sshd пускает **только по ключу**: в `/etc/ssh/sshd_config.d/` два файла,
и `50-lxc-android-config.conf` (`PasswordAuthentication=no`) применяется
после `10-nikel-test.conf` (`yes`), отключая пароль.

В рантайме `/etc` — это оверлей `/data/system-data/etc`, поэтому правка
образа не помогает. Чтобы включить пароль, править:

```
/data/system-data/etc/ssh/sshd_config.d/50-lxc-android-config.conf
```

Ключ установлен в двух местах (нужны оба):
- `/home/phablet/.ssh/authorized_keys` (в `ubuntu.img`)
- `/data/user-data/phablet/.ssh/authorized_keys` (рантайм-оверлей)

Права: `.ssh` = `700`, `authorized_keys` = `600`, владелец `32011:32011`.

## Если что-то не так

```bash
# состояние gadget
cat /sys/class/android_usb/android0/functions
cat /sys/class/android_usb/android0/enable
cat /sys/class/android_usb/f_rndis/wceis

# интерфейсы
ip -br a | grep -E 'rndis0|usb0'
ls /sys/class/udc              # должен быть musb-hdrc

# логи
tail -30 /var/log/nikel-usb.log
cat /var/log/nikel-state.log

# dmesg (только usb)
dmesg | grep -iE 'usb|rndis|gadget|udc|musb'
```
