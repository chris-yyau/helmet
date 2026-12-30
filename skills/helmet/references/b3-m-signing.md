#### H. _(Reserved — previously SSH Signing setup, moved to Section M. Commit Signing with SSH)_

#### M. Commit Signing with SSH (all machines)

SSH signing (Git 2.34+) is simpler than GPG — reuses existing SSH keys, no keyring management.

**One-time setup (already applied globally):**

```bash
# 1. Identify your SSH key (use whichever key you have)
#    Common: ~/.ssh/id_ed25519.pub, ~/.ssh/id_rsa.pub, or custom path
SSH_KEY="$HOME/.ssh/id_rsa.pub"  # ← adjust to your key

# 2. Configure git to use SSH signing
git config --global gpg.format ssh
git config --global user.signingkey "$SSH_KEY"
git config --global commit.gpgsign true      # enforce on all commits
git config --global tag.gpgsign true         # enforce on all tags

# 3. Create/append to allowed_signers file (for local signature verification)
#    Uses your git email as the principal — must match commit author email
EMAIL=$(git config --global user.email)
grep -qF "$EMAIL" ~/.ssh/allowed_signers 2>/dev/null || echo "$EMAIL $(cat "$SSH_KEY")" >> ~/.ssh/allowed_signers
git config --global gpg.ssh.allowedSignersFile ~/.ssh/allowed_signers

# 4. Load key into SSH agent
#    macOS: --apple-use-keychain persists passphrase across reboots
#    Linux: use ssh-add without the flag (or configure ssh-agent in shell profile)
ssh-add --apple-use-keychain "${SSH_KEY%.pub}"  # macOS; drop --apple-use-keychain on Linux
```

**GitHub setup (required for "Verified" badge):**

1. Go to **Settings > SSH and GPG keys**
2. Click **"New SSH key"**
3. Set **Key type** to **"Signing Key"** (not "Authentication Key")
4. Paste contents of your SSH public key file

The same key can be added as both Authentication and Signing key.

**Verification:**

```bash
# Check a commit signature locally
git log --show-signature -1

# Verify git config
git config --global --get gpg.format        # → ssh
git config --global --get commit.gpgsign    # → true
```

**New machine setup:**

```bash
# Copy SSH key pair to new machine, then:
SSH_KEY="$HOME/.ssh/id_rsa.pub"  # ← adjust to your key
ssh-add --apple-use-keychain "${SSH_KEY%.pub}"  # macOS; drop --apple-use-keychain on Linux

# Re-apply git config (not synced automatically)
git config --global gpg.format ssh
git config --global user.signingkey "$SSH_KEY"
git config --global commit.gpgsign true
git config --global tag.gpgsign true

# Set up allowed_signers
EMAIL=$(git config --global user.email)
grep -qF "$EMAIL" ~/.ssh/allowed_signers 2>/dev/null || echo "$EMAIL $(cat "$SSH_KEY")" >> ~/.ssh/allowed_signers
git config --global gpg.ssh.allowedSignersFile ~/.ssh/allowed_signers
```

**Why SSH over GPG:**
- Reuses existing SSH keys — no separate GPG keyring
- macOS Keychain handles passphrase — no gpg-agent needed
- GitHub supports SSH signatures natively since 2022
- Simpler key management for solo developer workflow

