@{
    # Каталог стратегий относительно корня upstream-проекта.
    StrategyDirectory = '.'

    # Читаются любые BAT-файлы из каталога стратегий.
    StrategyPattern = '*.bat'

    # $true включает поиск во вложенных каталогах StrategyDirectory.
    StrategySearchRecurse = $false

    # Штатный скрипт управления службой относительно корня проекта.
    ServiceScript = '.\service.bat'

    # Сколько лучших стратегий после быстрого прохода проверять точнее.
    ComparisonFinalists = 5

    # Число точных повторов для каждого финалиста.
    ComparisonPrecisionRounds = 2

    # Хранение журнала операций.
    LogRetentionDays = 30
    MaxLogSizeMB = 5
}
