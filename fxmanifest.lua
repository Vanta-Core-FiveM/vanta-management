fx_version 'cerulean'
game 'gta5'
lua54 'yes'
name 'vanta-management'
author 'Vanta Core (based on qb-management by Kakarot)'
description 'Boss menu for jobs and gangs for Vanta Core: employees online and offline, hiring, grades, stash and the business balance, all checked by the server'
version '3.0.0'
repository 'https://github.com/Vanta-Core-FiveM/vanta-management'

-- Resources that open qb-management's menu or use its exports keep working.
provide 'qb-management'

shared_scripts {
    '@vanta-core/shared/locale.lua',
    'locales/en.lua',
    'locales/*.lua',
    'config.lua',
}

-- No qb-menu, qb-input or PolyZone: the menu is a Vanta UI page and lib/zones.lua does the [E] prompts.
client_scripts {
    'lib/zones.lua',
    'client/main.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'server/main.lua',
    'server/compat.lua',
}

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/vanta.css',
    'html/management.css',
    'html/app.js',
}

dependencies {
    'vanta-core',
    'oxmysql',
}
