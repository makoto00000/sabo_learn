-- The files are in frontend/app/public/wallpapers.
UPDATE wallpapers SET src = replace(src, '.png', '.webp');
