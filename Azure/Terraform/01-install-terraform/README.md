# Install Terraform on Linux

Terraform isn't in Ubuntu's default package sources, so `apt` needs to be pointed at HashiCorp's own repo first, with a signing key so it can verify packages from it haven't been tampered with. Four steps:

Download HashiCorp's GPG signing key and store it where apt can trust it:
```bash
wget -O- https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
```

Register HashiCorp's apt repo, telling it to verify packages using that key:
```bash
echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com $(lsb_release -cs) main" | sudo tee /etc/apt/sources.list.d/hashicorp.list
```

Refresh apt's package index so it picks up the newly added repo:
```bash
sudo apt update
```

Install Terraform itself:
```bash
sudo apt install terraform
```

Verify:
```bash
terraform -version
```

## Uninstall

```bash
sudo apt remove --purge terraform
```
Optional — remove the added repo so `apt update` stops checking it:
```bash
sudo rm /etc/apt/sources.list.d/hashicorp.list
sudo rm /usr/share/keyrings/hashicorp-archive-keyring.gpg
```
