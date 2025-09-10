#!/bin/sh
echo "[emsenlog]: wordpress is waiting for mariadb that bought by oracle (not written)"
while ! nc -z mariadb 3306; do
  sleep 1
done
echo "[emsenlog]: ok, I guess mariadb is up"
curl -O https://wordpress.org/latest.tar.gz && \
tar -xzf latest.tar.gz --strip-components=1 && \
rm latest.tar.gz
sed -e "s/database_name_here/$MYSQL_DATABASE/" \
    -e "s/username_here/$MYSQL_USER/" \
    -e "s/password_here/$MYSQL_PASSWORD/" \
    -e "s/localhost/$MYSQL_HOSTNAME/" \
    wp-config-sample.php > wp-config.php
wp core install \
    --url="emsen.42.fr" \
    --title="$WP_TITLE" \
    --admin_user="$WP_ADMIN_USR" \
    --admin_password="$WP_ADMIN_PWD" \
    --admin_email="$WP_ADMIN_EMAIL" \
    --allow-root
wp user create "$WP_USR" "$WP_EMAIL" --user_pass="$WP_PWD" --role=author --allow-root
wp theme activate twentytwentyfour --allow-root
wp option update default_comment_status open --allow-root
wp option update comment_moderation 1 --allow-root
wp option update comment_whitelist 1 --allow-root
exec "$@"