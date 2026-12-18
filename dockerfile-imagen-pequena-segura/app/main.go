// API de existencias de la tienda. Solo biblioteca estándar.
//
//	GET /existencias?sku=CAM-001   unidades de un producto
//	GET /salud                     para el HEALTHCHECK y los balanceadores
//
// Con "-salud" el propio binario consulta /salud y sale con 0 o 1. Así la
// imagen puede tener healthcheck sin llevar curl ni una shell dentro.
//
// Autor: Alvaro Blanco Garay
package main

import (
	"context"
	_ "embed"
	"encoding/json"
	"errors"
	"flag"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

// Se rellena al compilar con -ldflags "-X main.version=..."
var version = "dev"

//go:embed existencias.json
var datos []byte

func rutas(existencias map[string]int) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /salud", func(w http.ResponseWriter, _ *http.Request) {
		responder(w, http.StatusOK, map[string]any{"estado": "ok", "version": version})
	})
	mux.HandleFunc("GET /existencias", func(w http.ResponseWriter, r *http.Request) {
		sku := r.URL.Query().Get("sku")
		n, ok := existencias[sku]
		if !ok {
			responder(w, http.StatusNotFound, map[string]any{"error": "sku desconocido"})
			return
		}
		responder(w, http.StatusOK, map[string]any{"sku": sku, "unidades": n})
	})
	return mux
}

func responder(w http.ResponseWriter, codigo int, cuerpo any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(codigo)
	_ = json.NewEncoder(w).Encode(cuerpo)
}

func comprobarSalud() int {
	c := http.Client{Timeout: 2 * time.Second}
	r, err := c.Get("http://127.0.0.1:8080/salud")
	if err != nil {
		return 1
	}
	defer r.Body.Close()
	if r.StatusCode != http.StatusOK {
		return 1
	}
	return 0
}

func main() {
	salud := flag.Bool("salud", false, "consulta /salud y sale")
	flag.Parse()
	if *salud {
		os.Exit(comprobarSalud())
	}

	existencias := map[string]int{}
	if err := json.Unmarshal(datos, &existencias); err != nil {
		log.Fatal(err)
	}
	if os.Getenv("PROVEEDOR_TOKEN") == "" {
		log.Print("aviso: sin PROVEEDOR_TOKEN, no se consultará al proveedor")
	}

	srv := &http.Server{Addr: ":8080", Handler: rutas(existencias), ReadHeaderTimeout: 5 * time.Second}

	// docker stop manda SIGTERM. Se dejan terminar las peticiones en curso.
	ctx, parar := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
	defer parar()
	go func() {
		log.Printf("version %s escuchando en :8080 (uid %d)", version, os.Getuid())
		if err := srv.ListenAndServe(); !errors.Is(err, http.ErrServerClosed) {
			log.Fatal(err)
		}
	}()

	<-ctx.Done()
	log.Print("señal recibida, cerrando")
	fin, cancelar := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancelar()
	if err := srv.Shutdown(fin); err != nil {
		log.Fatal(err)
	}
	log.Print("cerrado limpio")
}
