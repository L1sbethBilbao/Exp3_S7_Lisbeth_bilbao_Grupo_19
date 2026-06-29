# Guía de pruebas secuenciales — Semana 6 MiniMarket

**Estado:** `evidencia_collection.json` (BLOQUES A–G + C) + `MiniMarket_S6_Local.environment.json`

## Importar en Postman

1. **File → Import** → selecciona ambos archivos en `postman/`:
   - `evidencia_collection.json`
   - `MiniMarket_S6_Local.environment.json`
2. En la esquina superior derecha, elige el environment **MiniMarket Plus - Local S6**.
3. Verifica que `baseUrl` = `http://localhost:8080`.

## Requisitos previos

1. Iniciar la aplicación:
   ```powershell
   cd Exp2_S6_Lisbeth_bilbao_Grupo_19
   .\mvnw.cmd spring-boot:run
   ```
2. Esperar `Started MinimarketApplication` en consola.

## Usuarios demo (variables de entorno)

| Variable | Valor | Rol |
|----------|-------|-----|
| `usernameCliente` / `passwordCliente` | cliente1 / cliente123 | CLIENTE |
| `usernameEmpleado` / `passwordEmpleado` | empleado1 / empleado123 | EMPLEADO (cajero) |
| `usernameGerente` / `passwordGerente` | gerente1 / gerente123 | GERENTE (admin) |

## Roles Semana 6

| Operación | CLIENTE | EMPLEADO | GERENTE |
|-----------|---------|----------|---------|
| Crear/editar producto | 403 | 403 | 200 |
| Inventario movimientos | 403 | 200 | 200 |
| POST `/api/ventas/registrar` | 403 | 200 | 200 |
| Carrito | 200 | 200 | 200 |

## Colección Postman — bloques

| Bloque | Contenido |
|--------|-----------|
| **A** | RBAC/JWT actualizado S6 (empleado 403 en productos; gerente crea) |
| **B-Auth** | Refresh tokens |
| **B** | GAP seguridad, MFA, audit |
| **D** | XSS, SQLi, CSRF |
| **V** | Validaciones DTO → 400 |
| **E** | Ventas: stock, total, errores |
| **F** | Carrito e Inventario S5 |
| **G** | **Semana 6** — auth, permisos por entidad (evidencia actividad) |
| **C** | **AL FINAL** — Brute force |

## Runner desde PowerShell

```powershell
cd postman
.\run-postman-collection.ps1
```

## Evidencia para informe

- Captura Collection Runner con BLOQUE G en verde
- `mvn verify` → `target/site/jacoco/index.html`
- Jenkins build SUCCESS (opcional)
