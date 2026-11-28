# Příjemci secrets. Po změně seznamu: agenix -r (na stroji, který umí stávající secrets dešifrovat).
let
  # Administrátoři (mohou secrets upravovat)
  desktop = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDfz9yFYsombg3uBtCGNbYd157gVhqn2c58zpcv4sUQd dejvi@DESKTOP-RN8MS24";
  mac = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQC4qN7mVKIQvzV5RGJoQArSaGQqCFUALMMZk6kep6l7Dq9jy9ifGrerCcnxMZCTd54myGIFs7J4zQIPi/9xMGEGZB73h288yAYP4UbGUHl5AeUn37YJG67h4nTXDhLh9QZAeUwbc1noOgrO/WjaP7HaRLdMLyE3HyVtvew/264i0gua5Vx9Hr+b3t4IYyRVe7olh993hQrO9jNHQO4ZORmC2v3perM4Qyh0faxFcq3QFDUqV2S+EtXyEGus4leD+J4yHu9LeMsr0/wJPAPrNrjJ0iKqYH+t+s3arRSLab64SSr3Ji7IRo7lysKFQ93sWP8Nt2WQAq5muIF5d3c9G2SaiWzlqxzYmR1Omug2ClSpdg2ZkasIh/m70IX9ckxrs/HhIWBrIvOX4GSVTRAZc3cHjftJekCWMvtFEey6oSYE4J+TlpRydeUpHD3eP0gleCYVIPwdVl0NTlPsynfkxzs+DC90vftr7y60SY54Jhx3TaE+35+Y8adt3fQ1Hanl/Lc= daviddvorak@Davids-MacBook-Air.local";

  # Deploy klíč "produktu" – /var/lib/agenix/homelab.key na serveru (privátní část v password manageru)
  homelab = "age1a4w0crtw06lenwecwwkvd2c7fwhqgagx5n57pcnwjfpk99layalshyt800";

  # Přechodně: SSH host key současného Pi. Odebrat ve Fázi 8 (pak agenix -r).
  pi = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIQlV2MCMwyAAo7j8Spx2+f4TPT2YARmtF6oM60R08vV root@nixos";

  all = [ desktop mac homelab pi ];
in
{
  "userPassword.age".publicKeys = all;
  "stepcaPassword.age".publicKeys = all;
  "stepcaIntermediatePassword.age".publicKeys = all;
  "aiStackEnv.age".publicKeys = all;
  "opencloudEnv.age".publicKeys = all;

  # WireGuard (modul aktuálně neimportovaný, klíče zachované)
  "wg-private.age".publicKeys = all;
  "wg-psk.age".publicKeys = all;
}
