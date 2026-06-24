#!/bin/bash

# Настройка цвета для вывода в консоль
GREEN='\033[0;32m'
RED='\033[0;31m'
BLUE='\033[0;34m'
NC='\033[0;0m' # Без цвета

PORT=8080
URL="http://127.0.0.1:$PORT"

echo -e "${BLUE}=== СТАРТ АВТОМАТИЧЕСКИХ ТЕСТОВ БРОКЕРА ОЧЕРЕДЕЙ ===${NC}\n"

# Проверка, запущен ли сервер
if ! curl -s "$URL/health_check_test_fake" > /dev/null && [ $? -ne 0 ] && [ $? -ne 404 ]; then
    if curl -s "$URL/health_check_test_fake" 2>&1 | grep -q "Connection refused"; then
        echo -e "${RED}[ОШИБКА] Сервер не запущен на порту $PORT. Сначала запустите go run main.go -port $PORT${NC}"
        exit 1
    fi
fi

# ==============================================================================
echo -e "${BLUE}--- Шаг 1. Тестируем PUT (наполнение очередей) ---${NC}"

for item in "pet?v=cat" "pet?v=dog" "role?v=manager" "role?v=executive"
do
    echo -n "PUT /$item -> "
    STATUS=$(curl -s -o /dev/null -w "%{http_code}" -X PUT "$URL/$item")
    if [ "$STATUS" -eq 200 ]; then
        echo -e "${GREEN}Статус $STATUS (OK)${NC}"
    else
        echo -e "${RED}Статус $STATUS (ОШИБКА)${NC}"
    fi
done

# ==============================================================================
echo -e "\n${BLUE}--- Шаг 2. Тестируем PUT без параметра 'v' (Ожидается 400) ---${NC}"
echo -n "PUT /pet -> "
STATUS=$(curl -s -o /dev/null -w "%{http_code}" -X PUT "$URL/pet")
if [ "$STATUS" -eq 400 ]; then
    echo -e "${GREEN}Статус $STATUS (Успешно: Bad Request)${NC}"
else
    echo -e "${RED}Статус $STATUS (ОШИБКА, ожидали 400)${NC}"
fi

# ==============================================================================
echo -e "\n${BLUE}--- Шаг 3. Тестируем GET по принципу FIFO ---${NC}"

echo -n "GET /pet (Ожидаем cat) -> "
RESPONSE=$(curl -s "$URL/pet")
if [ "$RESPONSE" == "cat" ]; then
    echo -e "${GREEN}'$RESPONSE' (Успешно)${NC}"
else
    echo -e "${RED}'$RESPONSE' (ОШИБКА)${NC}"
fi

echo -n "GET /pet (Ожидаем dog) -> "
RESPONSE=$(curl -s "$URL/pet")
if [ "$RESPONSE" == "dog" ]; then
    echo -e "${GREEN}'$RESPONSE' (Успешно)${NC}"
else
    echo -e "${RED}'$RESPONSE' (ОШИБКА)${NC}"
fi

# ==============================================================================
echo -e "\n${BLUE}--- Шаг 4. Тестируем GET из пустой очереди (Ожидается 404) ---${NC}"
echo -n "GET /pet -> "
STATUS=$(curl -s -o /dev/null -w "%{http_code}" "$URL/pet")
if [ "$STATUS" -eq 404 ]; then
    echo -e "${GREEN}Статус $STATUS (Успешно: Not Found)${NC}"
else
    echo -e "${RED}Статус $STATUS (ОШИБКА, ожидали 404)${NC}"
fi

# ==============================================================================
echo -e "\n${BLUE}--- Шаг 5. Вычитываем оставшуюся очередь 'role' ---${NC}"

echo -n "GET /role (Ожидаем manager) -> "
RESPONSE=$(curl -s "$URL/role")
if [ "$RESPONSE" == "manager" ]; then
    echo -e "${GREEN}'$RESPONSE' (Успешно)${NC}"
else
    echo -e "${RED}'$RESPONSE' (ОШИБКА)${NC}"
fi

echo -n "GET /role (Ожидаем executive) -> "
RESPONSE=$(curl -s "$URL/role")
if [ "$RESPONSE" == "executive" ]; then
    echo -e "${GREEN}'$RESPONSE' (Успешно)${NC}"
else
    echo -e "${RED}'$RESPONSE' (ОШИБКА)${NC}"
fi

# ==============================================================================
echo -e "\n${BLUE}--- Шаг 6. Тестируем Long Polling: Срабатывание таймаута (Ожидается 404 через 3 секунды) ---${NC}"
echo -e "Запускаем ожидание на 3 секунды..."
START_TIME=$(date +%s)
STATUS=$(curl -s -o /dev/null -w "%{http_code}" "$URL/pet?timeout=3")
END_TIME=$(date +%s)
DURATION=$((END_TIME - START_TIME))

if [ "$STATUS" -eq 404 ] && [ "$DURATION" -ge 2 ]; then
    echo -e "${GREEN}Успешно! Клиент ждал $DURATION сек. Статус $STATUS (Not Found)${NC}"
else
    echo -e "${RED}ОШИБКА! Время ожидания: $DURATION сек, Статус: $STATUS${NC}"
fi

# ==============================================================================
echo -e "\n${BLUE}--- Шаг 7. Тестируем Long Polling: Успешное получение в процессе ожидания ---${NC}"
echo -e "Запускаем получателя в фоне с таймаутом 5 секунд..."

TMP_FILE=$(mktemp)
curl -s "$URL/pet?timeout=5" > "$TMP_FILE" &
PID_GET=$!

# Даем получателю полсекунды, чтобы гарантированно занять очередь ожидания
sleep 0.5

echo "Отправляем сообщение 'bird' через PUT..."
curl -s -X PUT "$URL/pet?v=bird" > /dev/null

# Ждем завершения фонового процесса получателя
wait $PID_GET

RESPONSE=$(cat "$TMP_FILE")
rm -f "$TMP_FILE"

if [ "$RESPONSE" == "bird" ]; then
    echo -e "${GREEN}Успешно! Ожидающий клиент мгновенно получил сообщение: '$RESPONSE'${NC}"
else
    echo -e "${RED}ОШИБКА! Ожидающий клиент получил: '$RESPONSE'${NC}"
fi

echo -e "\n${BLUE}=== ТЕСТИРОВАНИЕ ЗАВЕРШЕНО ===${NC}"
