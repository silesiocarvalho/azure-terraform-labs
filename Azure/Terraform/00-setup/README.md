# Setup

## Install Terraform on Linux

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

### Uninstall

```bash
sudo apt remove --purge terraform
```
Optional — remove the added repo so `apt update` stops checking it:
```bash
sudo rm /etc/apt/sources.list.d/hashicorp.list
sudo rm /usr/share/keyrings/hashicorp-archive-keyring.gpg
```

## Authenticate Terraform to Azure

### Install the Azure CLI

Needed before you can authenticate — Terraform's `azurerm` provider has no way to sign in to Azure on its own, it reuses whatever session the Azure CLI has cached. Microsoft's official install script handles everything apt-based Terraform installation required manually — adding the signing key, registering Microsoft's repo, and installing the package — in a single step:
```bash
curl -sL https://aka.ms/InstallAzureCLIDeb | sudo bash
```

Verify:
```bash
az version
```

### Log in

```bash
az login
```
This opens a browser, logs you into Azure, and caches credentials that Terraform's `azurerm` provider reuses automatically — no secrets need to live in any `.tf` file. This CLI-auth method is the simplest way to start; Service Principal auth (a separate, non-interactive credential) matters later mainly for CI/CD pipelines.

Confirm the right subscription is active:
```bash
az account show
az account list -o table
```

### Troubleshooting: `AADSTS50076` (MFA required)

That means the tenant holding your subscription requires multi-factor authentication and your sign-in didn't satisfy it.
1. For a personal Microsoft account, enable two-step verification at https://account.microsoft.com/security (or check https://mysignins.microsoft.com/security-info if that doesn't stick — Conditional Access sometimes reads registration from there instead).
2. Retry targeting the specific tenant: `az login --tenant <tenant-id>`.

### Uninstall the Azure CLI

```bash
sudo apt remove --purge azure-cli
```
Microsoft's install script also added its own repo/keyring — to remove those too (check the exact filenames first, they can vary slightly by install script version):
```bash
cat /etc/apt/sources.list.d/azure-cli.list
sudo rm /etc/apt/sources.list.d/azure-cli.list
sudo rm /etc/apt/keyrings/microsoft.gpg
```

Clean up afterward:
```bash
sudo apt autoremove
sudo apt update
```
