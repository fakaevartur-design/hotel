#!/bin/sh
cd "$(dirname "$0")"
if [ ! -d venv ]; then
    echo "Создаю виртуальное окружение..."
    python3 -m venv venv && venv/bin/pip install -r requirements.txt || exit 1
fi
exec venv/bin/python app.py "$@"
