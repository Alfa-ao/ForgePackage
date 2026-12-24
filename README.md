# ForgePackage

**ForgePackage** - консольный менеджер зависимостей для аддонов Allods Online. 
Инструмент автоматизирует загрузку, обновление и удаление сторонних библиотек с GitHub, а также управляет файлом `AddonDesc.(UIAddon).xdb`, корректно расставляя приоритеты загрузки Lua-скриптов.

## Возможности

- Автоматическая загрузка библиотек и их вложенных зависимостей с GitHub.
- Генерация и обновление `AddonDesc.(UIAddon).xdb` с учетом приоритетов скриптов.
- Управление файлом `forge.json` для аддонов и библиотек.
- Создание резервных копий папки `Packages` и файла `AddonDesc.(UIAddon).xdb` перед внесением изменений.

## Требования

- PowerShell 5.1 или выше.
- Linux - установить дополнение через менеджер пакетов:

    ```
    sudo snap install powershell --classic
    ```

    и запускайте скрипты командой pwsh.

## Запуск

Для запуска приложения требуется выполнить файл `run.bat`.
Скрипт автоматически настроит кодировку консоли и запустит `ForgePackage.ps1`.

- P.s: в Windows без `run.bat` будут падать скрипты из-за пробелов в пути.

## Режимы работы

При запуске предлагается выбрать один из двух режимов:

- **Addon** - сканирование папки с аддонами. Предназначен для разработчиков аддонов, использующих сторонние библиотеки.
- **Library** - создание `forge.json` для библиотеки. Предназначен для авторов библиотек, готовящих свой код к публикации.

## Команды управления - Addon

В режиме работы с аддоном доступны следующие команды:

- `install` - установить все зависимости, указанные в `forge.json`.
- `require <Владелец/Репозиторий>` - подключить новую библиотеку.
- `remove <Владелец/Репозиторий>` - удалить библиотеку и очистить файлы.
- `update all` - обновить все установленные библиотеки до последних версий.
- `update <Владелец/Репозиторий>` - обновить конкретную библиотеку.
- `list` - список установленных зависимостей.
- `exit` - завершить работу скрипта.

`https://github.com/<Владелец>/<Репозиторий>`

<!--

## Структура конфигурационных файлов

### forge.json

Файл описывает метаданные текущего проекта (аддона или библиотеки) и его зависимости.

**Пример для аддона:**
```json
{
    "version": "v2",
    "userAddonInfo": {
        "version": "2.5.1",
        "author": "Alfa-ao"
    },
    "name": "LibreAlchemyV2",
    "type": "Addon",
    "license": "MIT",
    "require": {
        "api": "18.0.00.26",
        "useCommonScripts": true,
        "Alfa-ao/DebugService": "v1.0.1.2",
        "Alfa-ao/DnDManager": "v1.5.0"
    },
    "ScriptFileRefs": {
        "Scripts/Config.lua": 50,
        "Scripts/ClassRecipeService.lua": 10,
        "Scripts/ClassSearchService.lua": 10,
        "Scripts/ClassViewService.lua": 10,
        "Scripts/ClassAlchemy.lua": 10,
        "Scripts/Main.lua": 0
    },
    "styleSheets": [
        "Widgets/Styles.(WidgetCss).xdb"
    ],
    "textsGroups": {
        "rus": "Texts/lang/rus/Locale.(UIRelatedTexts).xdb",
        "eng": "Texts/lang/eng/Locale.(UIRelatedTexts).xdb",
        "template": "Texts/template/Locale.(UIRelatedTexts).xdb"
    },
    "ForgeAddons": {
        "downloads": [
            "Scripts/*.lua",
            "Texts/lang/eng/*.txt",
            "Texts/lang/eng/Locale.(UIRelatedTexts).xdb",
            "Texts/lang/rus/*.txt",
            "Texts/lang/rus/Locale.(UIRelatedTexts).xdb",
            "Texts/template/Locale.(UIRelatedTexts).xdb",
            "Texts/template/RECIPE_LINE.txt",
            "Texts/TextContainerFormat.txt",
            "Textures/Background/Background.(WidgetLayerTiledTexture).xdb",
            "Textures/Background/Texture/*.xdb",
            "Textures/Background/Texture/Texture.(UITexture).bin",
            "Textures/DragResize/*.xdb",
            "Textures/DragResize/Texture/*.xdb",
            "Textures/DragResize/Texture/Texture.(UITexture).bin",
            "Widgets/*.xdb",
            "Widgets/DragResize/DragBottomRight.(WidgetButton).xdb",
            "AddonDesc.(UIAddon).xdb",
            "AddonDescription.txt",
            "AddonName.txt",
            "forge.json"
        ]
    }
}
```

**Пример для библиотеки:**
```json
{
    "version": "v2",
    "name": "SyntaxHighlighter",
    "type": "Library",
    "execute": {
        "unpack": [
            "SyntaxHighlighter.lua",
            "Styles.(WidgetCss).xdb"
        ]
    },
    "ScriptFileRefs": {
        "/Mods/SampleCommon/CoreScripts/AddonBase.lua": 100,
        "SyntaxHighlighter.lua": 20
    },
    "styleSheets": [
        "Styles.(WidgetCss).xdb"
    ]
}
```

**Описание полей:**
- `name` - имя проекта.
- `type` - тип проекта `Addon` или `Library`.
- `require` - список зависимостей. Для аддонов включает `api` и `useCommonScripts`. Для библиотек может содержать другие библиотеки.
- `ScriptFileRefs` - список файлов и их приоритетов загрузки.
- `execute.unpack` - "только для библиотек `Library`" список файлов, которые необходимо извлечь при установке.

### packages.json

Файл формируется автоматически в папке `Packages`. Хранит информацию об установленных зависимостях, их версиях и списках файлов. Изменение файла вручную **не рекомендуется**.
-->
## Для авторов библиотек

Чтобы библиотека поддерживалась ForgePackage, в разделе Assets репозитория должен находиться прикрепленный файл `forge.json`. 
Релизы на GitHub должны быть оформлены через механизм Tags (теги). Скрипт скачивает файлы, указанные в `forge.downloads`, напрямую из raw-контента репозитория по указанному тегу.

---

Больше информации - [Справочник](https://github.com/Alfa-ao/ForgePackage/wiki)
