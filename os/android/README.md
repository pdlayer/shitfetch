# Android / Termux

Backend ARM64 et x86_64, sans privilèges ni programmes externes.

- Propriétés système Bionic (et fichiers build.prop accessibles) : Android,
  fabricant, modèle de téléphone, SoC. Les correspondances de SoC reprennent
  la table du projet Zig à 1754368, pas une base externe.
- RAM et swap : /proc/meminfo ; si l'accès est refusé, sysinfo donne la RAM
  libre plutôt que MemAvailable, avec la mention `free-based`.
- Volume utilisateur /data, repli sur le chemin HOME réel puis /.
  Sous `--disk-all`, seuls les montages physiques pertinents de la table du
  processus sont inclus, sans partitions Android système redondantes.
- GPU via sysfs et propriétés, pilote EGL étiqueté séparément ;
  affichage via modes DRM annoncés ou dimensions virtuelles de framebuffer,
  explicitement étiquetés. Ces dimensions ne sont pas nécessairement le mode actif.
- Batterie via les fichiers power_supply accessibles. Si SELinux interdit
  toutes les mesures, le module reste vide ; Termux:API, adb et root ne
  sont pas requis. Pas de pourcentage de batterie simulé.
- Paquets : base dpkg de PREFIX (Termux), pas la liste des applications Android.
- CPU : nom SoC, nombre de CPU logiques en ligne, fréquence et cache de CPU0
  si les données sont lisibles. Le nombre de coeurs physiques n'est pas estimé.

ABI Bionic vérifiée dans les en-têtes officiels
[system_properties.h](https://github.com/aosp-mirror/platform_bionic/blob/master/libc/include/sys/system_properties.h),
[sysconf.h](https://github.com/aosp-mirror/platform_bionic/blob/master/libc/include/bits/sysconf.h)
et
[linux/sysinfo.h](https://github.com/aosp-mirror/platform_bionic/blob/master/libc/kernel/uapi/linux/sysinfo.h).
Compilation croisée et tests purs ne remplacent pas une exécution sur
le téléphone. Test ABI optionnel : `clang os/android/abi_check.c -o abi && ./abi`.
