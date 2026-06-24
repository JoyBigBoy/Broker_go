package main

import (
	"flag"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
)

// MessageQueue управляет очередью сообщений и списком ожидающих клиентов
type MessageQueue struct {
	mu        sync.Mutex
	messages  []string       // Слайс для хранения сообщений (FIFO)
	consumers []chan string  // Очередь каналов ожидающих клиентов (FIFO)
}

// Брокер хранит карту всех очередей и защищает её мьютексом
type Broker struct {
	mu     sync.RWMutex
	queues map[string]*MessageQueue
}

func NewBroker() *Broker {
	return &Broker{
		queues: make(map[string]*MessageQueue),
	}
}

// Получить или создать очередь по имени
func (b *Broker) getOrCreateQueue(name string) *MessageQueue {
	b.mu.Lock()
	defer b.mu.Unlock()
	if q, exists := b.queues[name]; exists {
		return q
	}
	q := &MessageQueue{
		messages:  make([]string, 0),
		consumers: make([]chan string, 0),
	}
	b.queues[name] = q
	return q
}

func main() {
	// Считываем порт из аргументов командной строки (например, -port 80)
	port := flag.Int("port", 8000, "Порт для запуска HTTP-сервера")
	flag.Parse()

	broker := NewBroker()

	// Маршрутизатор для всех запросов
	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		// Извлекаем имя очереди из URL (убираем ведущий слэш)
		queueName := strings.TrimPrefix(r.URL.Path, "/")
		if queueName == "" {
			http.Error(w, "Queue name is required", http.StatusBadRequest)
			return
		}

		q := broker.getOrCreateQueue(queueName)

		switch r.Method {
		case http.MethodPut:
			// Получаем параметр сообщения v
			v := r.URL.Query().Get("v")
			if v == "" {
				w.WriteHeader(http.StatusBadRequest)
				return
			}

			q.mu.Lock()
			// Если есть ожидающие клиенты, отдаем сообщение самому первому из них
			if len(q.consumers) > 0 {
				consumer := q.consumers[0]
				q.consumers = q.consumers[1:] // Сдвигаем очередь клиентов
				q.mu.Unlock()

				consumer <- v // Передаем сообщение в канал клиента
				w.WriteHeader(http.StatusOK)
				return
			}

			// Если ожидающих нет, просто кладем сообщение в хвост слайса
			q.messages = append(q.messages, v)
			q.mu.Unlock()
			w.WriteHeader(http.StatusOK)

		case http.MethodGet:
			q.mu.Lock()
			// Если в очереди есть готовое сообщение, сразу отдаем его
			if len(q.messages) > 0 {
				msg := q.messages[0]
				q.messages = q.messages[1:] // Сдвигаем очередь сообщений
				q.mu.Unlock()

				w.Header().Set("Content-Type", "text/plain")
				w.Write([]byte(msg))
				return
			}

			// Если сообщений нет, проверяем таймаут
			timeoutStr := r.URL.Query().Get("timeout")
			if timeoutStr == "" {
				q.mu.Unlock()
				w.WriteHeader(http.StatusNotFound)
				return
			}

			timeoutSec, err := strconv.Atoi(timeoutStr)
			if err != nil || timeoutSec <= 0 {
				q.mu.Unlock()
				w.WriteHeader(http.StatusNotFound)
				return
			}

			// Создаем канал для текущего клиента и добавляем в хвост получателей
			ch := make(chan string, 1)
			q.consumers = append(q.consumers, ch)
			q.mu.Unlock()

			// Ждем либо сообщение из канала, либо срабатывание таймера
			select {
			case msg := <-ch:
				w.Header().Set("Content-Type", "text/plain")
				w.Write([]byte(msg))
			case <-time.After(time.Duration(timeoutSec) * time.Second):
				// В случае таймаута безопасно удаляем канал клиента из списка ожидания
				q.mu.Lock()
				for i, consumer := range q.consumers {
					if consumer == ch {
						q.consumers = append(q.consumers[:i], q.consumers[i+1:]...)
						break
					}
				}
				q.mu.Unlock()
				w.WriteHeader(http.StatusNotFound)
			}

		default:
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
		}
	})

	address := fmt.Sprintf("127.0.0.1:%d", *port)
	fmt.Printf("Сервер запущен на %s\n", address)
	if err := http.ListenAndServe(address, nil); err != nil {
		fmt.Printf("Ошибка запуска сервера: %v\n", err)
	}
}
