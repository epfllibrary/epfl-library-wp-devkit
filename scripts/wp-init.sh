#!/bin/sh
set -eu

WP_PATH="/var/www/html"

echo "Waiting for WordPress files..."
until [ -f "$WP_PATH/wp-includes/version.php" ]; do
  sleep 2
done

# 1) Si wp-config est celui généré par l'image docker (getenv_docker), on le remplace
if [ -f "$WP_PATH/wp-config.php" ] && grep -q "getenv_docker" "$WP_PATH/wp-config.php"; then
  echo "Detected docker-generated wp-config.php, replacing it..."
  rm -f "$WP_PATH/wp-config.php"
fi

# 2) Créer wp-config.php si absent (et NE PAS réécrire systématiquement)
if [ ! -f "$WP_PATH/wp-config.php" ]; then
  echo "Creating wp-config.php..."
  wp config create \
    --path="$WP_PATH" \
    --dbname="$WORDPRESS_DB_NAME" \
    --dbuser="$WORDPRESS_DB_USER" \
    --dbpass="$WORDPRESS_DB_PASSWORD" \
    --dbhost="$WORDPRESS_DB_HOST" \
    --skip-check \
    --allow-root
else
  echo "wp-config.php already present."
fi

# 3) Fix droits (WSL/bind mounts) : wp-content doit être writable par www-data
echo "Ensuring wp-content permissions..."
mkdir -p "$WP_PATH/wp-content/uploads" || true
chown -R www-data:www-data "$WP_PATH/wp-content" || true
chmod -R u+rwX,go+rX "$WP_PATH/wp-content" || true

# 4) Attente DB robuste (utilise WORDPRESS_DB_HOST au lieu de 'db:3306')
DB_HOST="${WORDPRESS_DB_HOST%:*}"
DB_PORT="${WORDPRESS_DB_HOST#*:}"
[ "$DB_PORT" = "$WORDPRESS_DB_HOST" ] && DB_PORT="3306"

echo "Waiting for DB connection (max 60s)..."
i=0
until mariadb --protocol=tcp --ssl=0 \
  -h "$DB_HOST" -P "$DB_PORT" -u"$WORDPRESS_DB_USER" -p"$WORDPRESS_DB_PASSWORD" \
  -e "SELECT 1;" "$WORDPRESS_DB_NAME" >/dev/null 2>&1; do
  i=$((i+1))
  if [ "$i" -ge 30 ]; then
    echo "DB still not reachable after 60s"
    echo "Trying one last time with verbose output:"
    mariadb --protocol=tcp --ssl=0 \
      -h "$DB_HOST" -P "$DB_PORT" -u"$WORDPRESS_DB_USER" -p"$WORDPRESS_DB_PASSWORD" \
      -e "SELECT 1;" "$WORDPRESS_DB_NAME" || true
    exit 1
  fi
  sleep 2
done
echo "DB connection OK."

# 5) Installer WP si nécessaire
if ! wp core is-installed --path="$WP_PATH" --allow-root >/dev/null 2>&1; then
  echo "Installing WordPress..."
  wp core install \
    --path="$WP_PATH" \
    --url="$WP_URL" \
    --title="$WP_TITLE" \
    --admin_user="$WP_ADMIN_USER" \
    --admin_password="$WP_ADMIN_PASSWORD" \
    --admin_email="$WP_ADMIN_EMAIL" \
    --skip-email \
    --allow-root
else
  echo "WordPress already installed."
fi

# 6) Activer thème + forcer template/stylesheet
echo "Activating theme..."
if wp theme is-installed "$WP_THEME" --path="$WP_PATH" --allow-root >/dev/null 2>&1; then
  wp theme activate "$WP_THEME" --path="$WP_PATH" --allow-root || true
  wp option update template "$WP_THEME" --path="$WP_PATH" --allow-root || true
  wp option update stylesheet "$WP_THEME" --path="$WP_PATH" --allow-root || true
else
  echo "Theme '$WP_THEME' not found. Available themes:"
  wp theme list --path="$WP_PATH" --allow-root || true
fi

# 7) Plugin principal
echo "Activating plugin..."
wp plugin activate "$WP_PLUGIN" --path="$WP_PATH" --allow-root || true

# 8) Polylang
echo "Installing Polylang (multilang support)..."
if wp plugin is-installed polylang --path="$WP_PATH" --allow-root >/dev/null 2>&1; then
  wp plugin activate polylang --path="$WP_PATH" --allow-root || true
else
  # Si le dossier existe mais WP ne le voit pas comme "installé" (reste d'un ancien bind mount),
  # on le supprime puis on installe proprement.
  if [ -d "$WP_PATH/wp-content/plugins/polylang" ]; then
    rm -rf "$WP_PATH/wp-content/plugins/polylang"
  fi
  wp plugin install polylang --activate --path="$WP_PATH" --allow-root
fi

# 9) Langues WordPress (interface)
wp language core install en_US --path="$WP_PATH" --allow-root || true
wp language core install fr_FR --activate --path="$WP_PATH" --allow-root || true

# 10) Langues Polylang (contenu)
echo "Configuring Polylang languages (EN/FR)..."
wp eval '
if (!function_exists("PLL")) { echo "Polylang API not available\n"; return; }
$model = PLL()->model;

function ensure_lang($model, $slug, $name, $locale) {
  $exists = $model->get_language($slug);
  if ($exists) { echo "exists: $slug\n"; return; }
  $model->add_language([
    "slug" => $slug,
    "name" => $name,
    "locale" => $locale,
    "rtl" => 0,
  ]);
  echo "created: $slug\n";
}

ensure_lang($model, "en", "English", "en_US");
ensure_lang($model, "fr", "Français", "fr_FR");
' --path="$WP_PATH" --allow-root || true

echo "Done."
