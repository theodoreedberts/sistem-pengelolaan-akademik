"""Patch helper: paste this section into existing database/main.py as described."""
from fastapi import Depends
from auth import get_current_user, require_roles
from auth_routes import router as auth_router
from portal_routes import router as portal_router

# Add these lines once, after app = FastAPI(...):
app.include_router(auth_router)
app.include_router(portal_router)

# Replace current endpoint decorators:
# @app.get('/api/students') -> @app.get('/api/students') + user=Depends(require_roles('admin'))
# @app.post('/api/simulate') -> @app.post('/api/simulate') + user=Depends(require_roles('admin'))
# @app.get('/api/sp/options') -> user=Depends(require_roles('admin'))
# All six @app.post('/api/sp/...') endpoints -> user=Depends(require_roles('admin'))
