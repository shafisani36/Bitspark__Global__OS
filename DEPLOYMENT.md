# AWS Production Deployment & Auto-Deploy Pipeline

This project includes a zero-downtime CI/CD pipeline using **GitHub Actions** and **AWS EC2**.
Every push to `main` or `master` automatically runs PHPUnit tests, builds Vite assets, and deploys to your EC2 server.

---

## 1. One-Time AWS Setup

1. **Launch an EC2 Instance** (Ubuntu 24.04 LTS, e.g., `t3.small` or `t3.micro`).
   - Open Security Group inbound ports: **22 (SSH)**, **80 (HTTP)**, **443 (HTTPS)**.
2. **Create an RDS Database** (MySQL 8 or PostgreSQL) in the same VPC and allow EC2's Security Group on port `3306` / `5432`.
3. **Provision the EC2 Server** (SSH in, upload/clone the `deploy/` folder, and run):
   ```bash
   sudo bash deploy/server-setup.sh yourdomain.com
   ```
4. **Create Production `.env`** on the EC2 server at `/var/www/bitspark/shared/.env`:
   ```env
   APP_NAME="Bitspark Business OS"
   APP_ENV=production
   APP_KEY=base64:YOUR_GENERATED_KEY
   APP_DEBUG=false
   APP_URL=https://yourdomain.com

   DB_CONNECTION=mysql
   DB_HOST=your-rds-endpoint.rds.amazonaws.com
   DB_PORT=3306
   DB_DATABASE=bitspark
   DB_USERNAME=admin
   DB_PASSWORD=your-strong-password
   ```
   Generate a fresh `APP_KEY` locally with `php artisan key:generate --show`.
5. **(Optional) Enable HTTPS with Let's Encrypt**:
   ```bash
   sudo apt install -y certbot python3-certbot-nginx
   sudo certbot --nginx -d yourdomain.com
   ```

---

## 2. One-Time GitHub Setup

1. Push this repository to GitHub (`main` or `master` branch).
2. In your GitHub repo, go to **Settings → Secrets and variables → Actions → New repository secret** and add:
   - `EC2_HOST` — Your EC2 Public IP or domain (e.g., `54.123.45.67`)
   - `EC2_USER` — SSH username (e.g., `ubuntu`)
   - `EC2_SSH_KEY` — Contents of your `.pem` private key used to SSH into EC2

---

## 3. How Live Auto-Deploy Works

Once configured, pushing to `main` or `master` triggers [.github/workflows/deploy.yml](.github/workflows/deploy.yml):
1. **Test & Build**: Installs Composer & npm packages, builds Vite assets (`npm run build`), and runs `php artisan test`.
2. **Sync**: Transfers the release + built assets to `/var/www/bitspark/releases/<commit-sha>`.
3. **Activate**: Runs `deploy/remote-deploy.sh` to link shared `.env` and `storage/`, run `php artisan migrate --force`, cache config/routes/views (`php artisan optimize`), atomically swap `/var/www/bitspark/current`, reload `php8.2-fpm`, and restart queue workers.
