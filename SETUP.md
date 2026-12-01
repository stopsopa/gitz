# Git-crypt + GPG setup and operations (macOS)

## 1. Install dependencies

Using Homebrew:

```bash
brew install git-crypt gnupg pinentry-mac
```

Verify:

```bash
git-crypt --version
gpg --version
```

## 2. Configure GPG agent on macOS

### Configure pinentry

Create the GPG configuration directory:

```bash
mkdir -p ~/.gnupg
chmod 700 ~/.gnupg
```

Configure the graphical passphrase prompt:

```bash
echo "pinentry-program $(brew --prefix)/bin/pinentry-mac" >> ~/.gnupg/gpg-agent.conf
```

### Configure shell

Add to `~/.zshrc`:

```bash
export GPG_TTY="$(tty)"
gpgconf --launch gpg-agent
```

Reload:

```bash
source ~/.zshrc
```

### Start or restart GPG agent

```bash
gpgconf --launch gpg-agent
```

Restart after configuration changes:

```bash
gpgconf --kill gpg-agent
gpgconf --launch gpg-agent
```

Check agent status:

```bash
gpg-connect-agent 'getinfo version' /bye
```

Note: GPG agent normally starts automatically when a GPG operation requires it. You do not need to run a separate macOS service.

---

## 3. Generate your GPG key

Generate a personal key:

```bash
gpg --full-generate-key
```

Recommended choices:

- Key type: RSA and RSA (or another supported modern OpenPGP key type)
- Key size: 4096 bits if choosing RSA
- Expiration: 1-2 years
- Name: Your name
- Email: Your email
- Passphrase: Strong, unique passphrase

List your keys:

```bash
gpg --list-secret-keys --keyid-format=long
```

Show fingerprints:

```bash
gpg --fingerprint
```

Get your key ID:

```bash
gpg --list-secret-keys --keyid-format=long
```

Use the full fingerprint when identifying your key in scripts and documentation.

Set a shell variable for convenience:

```bash
export GPG_KEY="YOUR_FULL_FINGERPRINT"
```

### Where are GPG keys stored?

GPG stores its data in:

```text
~/.gnupg/
```

Important files/directories:

```text
~/.gnupg/
├── private-keys-v1.d/   # Private key material
├── pubring.kbx          # Public keys
├── trustdb.gpg          # Trust database
├── gpg.conf             # GPG configuration
└── gpg-agent.conf       # Agent configuration
```

Do not manually edit these files.

---

## 4. Back up your GPG keys

Create a backup directory outside your Git repositories:

```bash
mkdir -p ~/secure-backups/gpg
chmod 700 ~/secure-backups/gpg
```

Export public key:

```bash
gpg --armor --export "$GPG_KEY" \
  > ~/secure-backups/gpg/public-key.asc
```

Export private key:

```bash
gpg --armor --export-secret-keys "$GPG_KEY" \
  > ~/secure-backups/gpg/private-key.asc
```

Export owner trust:

```bash
gpg --export-ownertrust \
  > ~/secure-backups/gpg/ownertrust.txt
```

Protect the backup files:

```bash
chmod 600 ~/secure-backups/gpg/*
```

**IMPORTANT:** The private key backup is highly sensitive. Store it encrypted, preferably on an offline backup medium. Never commit it to Git or upload it unencrypted to cloud storage.

To restore on another machine:

```bash
gpg --import public-key.asc
gpg --import private-key.asc
gpg --import-ownertrust ownertrust.txt
```

Verify:

```bash
gpg --list-secret-keys
```

---

## 5. Initialize git-crypt in a repository

Go to the repository:

```bash
cd ~/projects/my-project
```

Initialize:

```bash
git-crypt init
```

Grant your GPG identity access:

```bash
git-crypt add-gpg-user "$GPG_KEY"
```

This creates encrypted copies of the repository's symmetric key inside:

```text
.git-crypt/
```

These files are committed to the repository.

They do not contain your plaintext GPG private key.

### Verify initialization

```bash
git-crypt status
```

---

## 6. Configure which files should be encrypted

The list of encrypted files is stored in:

```text
.gitattributes
```

This file belongs in the root of the repository and should be committed to Git.

Example:

```gitattributes
# Environment files
.env filter=git-crypt diff=git-crypt
.env.* filter=git-crypt diff=git-crypt

# Secrets directory
secrets/** filter=git-crypt diff=git-crypt

# Production configuration
config/production.json filter=git-crypt diff=git-crypt

# Certificates and private keys
*.pem filter=git-crypt diff=git-crypt
*.key filter=git-crypt diff=git-crypt
```

Important: do not encrypt `.gitattributes`, `.gitignore`, or `.gitmodules`.

Make sure the rules exist before staging sensitive files for the first time.

### Add a file to the encryption list

For example, add:

```gitattributes
config/database.json filter=git-crypt diff=git-crypt
```

Then:

```bash
git add .gitattributes
git add config/database.json
git commit -m "Encrypt database configuration"
```

### Add an entire directory

For example:

```gitattributes
secrets/** filter=git-crypt diff=git-crypt
```

This matches files recursively under `secrets/`.

### Remove a file from the encryption list

Remove its rule from `.gitattributes`.

For example, remove:

```gitattributes
config/database.json filter=git-crypt diff=git-crypt
```

Then stage the attributes change and the file:

```bash
git add .gitattributes
git add config/database.json
git commit -m "Stop encrypting database configuration"
```

The next committed version will be plaintext.

**Warning:** Removing an encryption rule does not erase the encrypted versions from previous commits. Also, once the plaintext version is committed, it becomes part of Git history.

### Inspect encrypted files

Show all files and their encryption status:

```bash
git-crypt status
```

Show only encrypted files:

```bash
git-crypt status -e
```

Show only unencrypted files:

```bash
git-crypt status -u
```

Repair files that were staged before encryption rules were configured:

```bash
git-crypt status --fix
```

---

## 7. Understand the repository key

Each repository has its own symmetric encryption key.

GPG does not encrypt every file individually. Instead:

1. git-crypt generates a symmetric repository key.
2. Git-crypt encrypts selected files using that key.
3. GPG encrypts the repository key for each authorized user.
4. Encrypted copies of the repository key are stored in `.git-crypt/`.

The repository key is not the same as your GPG key.

### Export a backup of the repository key

Inside the repository:

```bash
mkdir -p ~/secure-backups/git-crypt

git-crypt export-key \
  ~/secure-backups/git-crypt/my-project.key
```

Protect it:

```bash
chmod 600 ~/secure-backups/git-crypt/my-project.key
```

This exported file is effectively a master key for decrypting all files protected by that repository key.

Keep it offline and encrypted.

### Restore access using the exported repository key

On another machine:

```bash
git clone git@github.com:USER/my-project.git
cd my-project

git-crypt unlock ~/secure-backups/git-crypt/my-project.key
```

You do not need GPG for this particular recovery method.

---

## 8. Normal Git workflow

After initial setup, your workflow is simply:

```bash
git add .
git commit -m "Update configuration"
git push
```

Encryption happens automatically.

When pulling changes:

```bash
git pull
```

Files are automatically decrypted, provided the repository is unlocked and your GPG key is available.

When cloning for the first time:

```bash
git clone git@github.com:USER/my-project.git
cd my-project

git-crypt unlock
```

Lock the repository manually:

```bash
git-crypt lock
```

Unlock it again:

```bash
git-crypt unlock
```

---

## 9. Add another user

Import their public GPG key:

```bash
gpg --import collaborator-public-key.asc
```

Verify the fingerprint with the collaborator through a trusted channel:

```bash
gpg --fingerprint
```

Grant access:

```bash
git-crypt add-gpg-user COLLABORATOR_FINGERPRINT
```

The command creates and commits the GPG-encrypted repository key for that user.

Push the changes:

```bash
git push
```

They can now clone and unlock the repository:

```bash
git clone git@github.com:USER/my-project.git
cd my-project
git-crypt unlock
```

