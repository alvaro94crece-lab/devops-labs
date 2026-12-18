package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestRutas(t *testing.T) {
	h := rutas(map[string]int{"CAM-001": 42, "CAM-002": 0})
	casos := []struct {
		ruta   string
		codigo int
		cuerpo string
	}{
		{"/salud", http.StatusOK, `"estado":"ok"`},
		{"/existencias?sku=CAM-001", http.StatusOK, `"unidades":42`},
		{"/existencias?sku=CAM-002", http.StatusOK, `"unidades":0`}, // agotado no es lo mismo que inexistente
		{"/existencias?sku=NADA", http.StatusNotFound, "sku desconocido"},
	}
	for _, c := range casos {
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest(http.MethodGet, c.ruta, nil))
		if w.Code != c.codigo || !strings.Contains(w.Body.String(), c.cuerpo) {
			t.Errorf("%s: %d %s", c.ruta, w.Code, w.Body.String())
		}
	}
}
