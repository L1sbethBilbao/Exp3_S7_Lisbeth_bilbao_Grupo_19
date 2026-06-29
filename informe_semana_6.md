# Informe técnico — Semana 6
## Aplicando mecanismos de autenticación y validación con pruebas unitarias

**Proyecto:** MiniMarket Plus — Grupo 19  
**Integrante:** Lisbeth Bilbao  
**Fecha:** Junio 2026

---

## 1. Resumen técnico del avance

El trabajo de las semanas 4 y 5 sentó las bases del dominio (entidades, servicios, repositorios y pruebas unitarias de `CarritoServiceImpl`, `InventarioServiceImpl` y `VentaServiceImpl`). En la semana 6 se consolidó la **autenticación y autorización** sobre ese dominio:

- JWT stateless con roles `CLIENTE`, `EMPLEADO` (cajero) y `GERENTE` (administrador).
- Restricciones alineadas con la actividad: solo el **administrador** crea/edita productos y categorías; solo **cajero o administrador** registra ventas; el **inventario** queda restringido a personal de tienda.
- Ampliación de pruebas según retroalimentación de la semana 5: JaCoCo sin excluir `entity`/`dto`, pruebas parametrizadas, concurrencia de stock, aserciones de mensajes de excepción, escenarios multi-ítem e integración con contexto Spring.

---

## 2. Diseño y justificación de pruebas por entidad

### Producto
- **Objetivo:** Solo `GERENTE` puede modificar el catálogo (POST/PUT).
- **Pruebas:** `ConfigSpringSecurityTest` con `@WithMockUser` — cliente y empleado reciben 403; gerente recibe 200.
- **Justificación:** Valida la capa de seguridad HTTP sin depender solo de mocks de servicio.

### Inventario
- **Objetivo:** Movimientos de entrada/salida solo con permiso de empleado o gerente.
- **Pruebas:** `InventarioServiceImplTest` (unitarias), `CantidadesLimiteParameterizedTest` (cantidades 0, negativas, nulas), `InventarioStockConcurrencyIntegrationTest` (dos hilos con salidas concurrentes).
- **Justificación:** Cubre reglas de negocio, límites y comportamiento bajo concurrencia (documenta riesgo sin `@Version` en `Producto`).

### Venta
- **Objetivo:** Solo cajero/administrador registra ventas; cálculo correcto con varios ítems.
- **Pruebas:** `VentaServiceImplTest` (incluye multi-ítem y mensajes de `StockInsuficienteException`), `VentaRegistroIntegrationTest` (login JWT real → registrar venta).
- **Justificación:** Combina lógica de negocio aislada con contrato controlador–servicio–repositorio.

### Usuario / Autenticación
- **Objetivo:** Login válido e inválido; cliente no puede registrar ventas a nivel de servicio.
- **Pruebas:** `AuthControllerTest`, `UsuarioServiceImplTest` (cliente excluido de `puedeRegistrarVenta`), `ConfigSpringSecurityTest` (401/200 en login).
- **Justificación:** Separa autenticación (credenciales) de autorización (roles en endpoints y reglas de negocio).

---

## 3. Configuración del entorno de pruebas

| Herramienta | Versión / uso |
|-------------|----------------|
| JUnit 5 | `@Test`, `@ParameterizedTest`, `@SpringBootTest` |
| Mockito | `@ExtendWith(MockitoExtension.class)` en servicios |
| Spring Security Test | `@WithMockUser`, `MockMvc` |
| JaCoCo | `jacoco-maven-plugin` 0.8.12 en fase `verify` |
| H2 | Base en memoria para integración |

**Comandos:**
```powershell
.\mvnw.cmd test      # Ejecutar pruebas
.\mvnw.cmd verify    # Pruebas + reporte JaCoCo + umbrales
```

**Umbrales JaCoCo (`pom.xml`):**
- Bundle: ≥ 80 % líneas
- Clases clave: ≥ 90 % en `UsuarioServiceImpl`, `VentaServiceImpl`, `CarritoServiceImpl`, `InventarioServiceImpl`
- **Cambio S5→S6:** Se eliminaron exclusiones de `entity/**` y `dto/**`; se añadieron `EntityRelacionesTest` y `DtoValidationTest`.

---

## 4. Resultados y análisis de cobertura

- **Ejecución:** `mvn verify` finaliza con éxito (todas las pruebas verdes).
- **Reporte:** `target/site/jacoco/index.html`
- **Métricas:** La cobertura incluye ahora entidades y DTOs, ofreciendo una medición más fiel del dominio.

### Endpoints protegidos (evidencia en tests)

| Endpoint | Sin token / CLIENTE | EMPLEADO | GERENTE |
|----------|---------------------|----------|---------|
| `GET /api/inventario` | 401 / 403 | 200 | 200 |
| `POST /api/productos` | 401 / 403 | 403 | 200 |
| `POST /api/ventas/registrar` | 401 / 403 | 200 | 200 |
| `POST /api/auth/login` (credenciales inválidas) | 401 | — | — |

---

## 5. Mejoras aplicadas tras retroalimentación Semana 5

| Punto del profesor | Acción realizada |
|--------------------|------------------|
| Incluir `entity` y `dto` en JaCoCo | Exclusiones removidas en `pom.xml`; tests `EntityRelacionesTest`, `DtoValidationTest` |
| Escenarios de concurrencia en stock | `InventarioStockConcurrencyIntegrationTest` |
| Pruebas parametrizadas (cantidades límite) | `CantidadesLimiteParameterizedTest` |
| Aserciones sobre mensajes de excepción | `hasMessage` / `hasMessageContaining` en Carrito, Venta, Inventario |
| Múltiples ítems en carrito/venta | Tests multi-ítem en `CarritoServiceImplTest` y `VentaServiceImplTest` |
| Integración entre capas | `VentaRegistroIntegrationTest`, ampliación de `ConfigSpringSecurityTest` |
| Fechas estables en fixtures | `TestFixtures` usa `Instant` fijo (`2024-06-15T10:00:00Z`) |
| Sanitización con entradas maliciosas | `InputSanitizerTest` ampliado + registro con username XSS en MockMvc |
| Pruebas de contrato Spring | Login JWT → venta con `MockMvc` |

---

## 6. Ajustes de seguridad (actividad Semana 6)

| Cambio | Archivo |
|--------|---------|
| POST/PUT productos solo `GERENTE` | `ProductoController` |
| POST/PUT categorías solo `GERENTE` | `CategoriaController` |
| `POST /api/ventas/registrar` → `EMPLEADO_O_GERENTE` | `VentaController` |
| `puedeRegistrarVenta` solo EMPLEADO/GERENTE | `UsuarioServiceImpl` |

---

## 7. Recomendaciones futuras

1. **Bloqueo optimista:** Agregar `@Version` en `Producto` para evitar condiciones de carrera en stock bajo alta concurrencia.
2. **OpenAPI:** Documentar la API con springdoc para facilitar auditoría de permisos por endpoint.
3. **Validación de cantidades en servicio:** Rechazar cantidades ≤ 0 en `validarStockDisponible` además de la validación `@Min` en DTOs.
4. **Rate limiting distribuido:** Reemplazar mapas en memoria por Redis si se despliegan múltiples instancias.

---

## 8. Evidencia de ejecución

> **Instrucción:** Adjuntar capturas de:
> - Consola con `mvn verify` exitoso
> - `target/site/jacoco/index.html` (resumen de cobertura)
> - Ejemplo de `ConfigSpringSecurityTest` o `VentaRegistroIntegrationTest` en verde

Ejemplo de salida esperada:
```
Tests run: 423, Failures: 0, Errors: 0, Skipped: 0
BUILD SUCCESS
```

---

*Informe generado como parte de la entrega sumativa Semana 6 — MiniMarket Plus.*
