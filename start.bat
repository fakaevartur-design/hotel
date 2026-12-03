@echo off
chcp 65001 >nul
cd /d "%~dp0"
if not exist venv (
    echo Создаю виртуальное окружение...
    python -m venv venv || (echo Не найден Python. Установите его с python.org и поставьте галочку "Add to PATH". & pause & exit /b 1)
    venv\Scripts\python -m pip install -r requirements.txt
)
venv\Scripts\python app.py %*
pause
