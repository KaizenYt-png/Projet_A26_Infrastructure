# Note technique : Contournement du bug SSSD

Lors du déploiement, nous avons rencontré un bug connu de SSSD sur Ubuntu empêchant la résolution dynamique des groupes POSIX (le groupe était bien dans LDAP mais `getent group` ne le retournait pas).

**Solution appliquée :**
Création d'un groupe local de secours avec le même GID que LDAP (`gid=10001`) pour assurer le bon fonctionnement des permissions Samba, tout en conservant l'authentification des utilisateurs 100% via LDAP.
