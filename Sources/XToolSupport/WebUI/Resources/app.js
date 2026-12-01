(() => {
    const tokenMeta = document.querySelector('meta[name="devxtool-token"]');
    const SESSION_TOKEN = tokenMeta ? tokenMeta.getAttribute('content') : '';

    const state = {
        activeView: 'overview',
        overview: null,
        doctor: null,
        jobs: [],
        selectedJobId: null,
        selectedDeviceUdid: null,
        selectedDSResource: 'teams',
        buildConfig: 'debug',
        browsePath: null,
        browseParent: null,
        pollTimer: null,
    };

    const $ = (id) => document.getElementById(id);

    function escapeHtml(text) {
        return String(text ?? '')
            .replace(/&/g, '&amp;')
            .replace(/</g, '&lt;')
            .replace(/>/g, '&gt;')
            .replace(/"/g, '&quot;');
    }

    function showToast(message, isError = false) {
        const container = $('toast-container');
        const toast = document.createElement('div');
        toast.className = `toast${isError ? ' toast-error' : ''}`;
        toast.textContent = message;
        container.appendChild(toast);
        setTimeout(() => toast.remove(), 3600);
    }

    async function api(method, path, body = null) {
        const headers = {};
        if (method !== 'GET' && method !== 'HEAD') {
            headers['X-DevXTool-Token'] = SESSION_TOKEN;
            headers['Content-Type'] = 'application/json';
        }
        const res = await fetch(path, {
            method,
            headers,
            body: body ? JSON.stringify(body) : undefined,
        });
        const data = await res.json().catch(() => ({}));
        if (!res.ok) {
            throw new Error(data.error || `Request failed (${res.status})`);
        }
        return data;
    }

    /* Theme */
    function initTheme() {
        const saved = localStorage.getItem('devxtool-theme');
        const prefersDark = window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches;
        const theme = saved || (prefersDark ? 'dark' : 'light');
        applyTheme(theme);
    }

    function applyTheme(theme) {
        document.documentElement.setAttribute('data-theme', theme);
        localStorage.setItem('devxtool-theme', theme);
        $('theme-label').textContent = theme === 'dark' ? 'Light Mode' : 'Dark Mode';
    }

    /* Navigation */
    const VIEW_TITLES = {
        overview: 'Overview',
        project: 'Project',
        devices: 'Devices',
        developer: 'Developer Services',
        doctor: 'Doctor',
    };

    function switchView(viewName) {
        state.activeView = viewName;
        $('page-title').textContent = VIEW_TITLES[viewName] || 'devxtool';
        document.querySelectorAll('.nav-item').forEach((btn) => {
            const active = btn.dataset.view === viewName;
            btn.classList.toggle('active', active);
            btn.setAttribute('aria-selected', String(active));
        });
        document.querySelectorAll('.view').forEach((sec) => {
            const active = sec.id === `view-${viewName}`;
            sec.classList.toggle('active', active);
            sec.hidden = !active;
        });
        $('sidebar').classList.remove('open');

        if (viewName === 'doctor' && !state.doctor) {
            loadDoctor();
        } else if (viewName === 'devices') {
            loadDevices();
        }
    }

    /* Overview & Project rendering */
    async function loadOverview() {
        try {
            const data = await api('GET', '/api/overview');
            state.overview = data;
            renderOverview(data);
            renderProject(data.workspace, data.isMacOS);
            renderAuthPanel(data.auth);
        } catch (err) {
            showToast(err.message, true);
        }
    }

    function renderOverview(data) {
        $('sidebar-version').textContent = `${data.toolName} ${data.version} • ${data.platform}`;

        const ws = data.workspace;
        const projectName = ws.hasPackageSwift
            ? (ws.packageName || ws.path.split('/').pop())
            : 'No SwiftPM Project';
        $('ov-project-name').textContent = projectName;
        $('ov-project-path').textContent = ws.path;

        if (data.sdk.managedByXcode) {
            $('ov-sdk-status').textContent = 'Xcode SDK';
            $('ov-sdk-detail').textContent = 'Native macOS iOS SDK';
        } else if (data.sdk.installed) {
            $('ov-sdk-status').textContent = data.sdk.upToDate ? 'Installed' : 'Update Available';
            $('ov-sdk-detail').textContent = `v${data.sdk.version} (${data.sdk.flavor})`;
        } else {
            $('ov-sdk-status').textContent = 'Not Installed';
            $('ov-sdk-detail').textContent = 'Run devxtool setup';
        }

        $('ov-auth-status').textContent = data.auth.loggedIn
            ? (data.auth.expired ? 'Session Expired' : 'Signed In')
            : 'Not Signed In';
        $('ov-auth-detail').textContent = data.auth.label;

        const count = data.devices.length;
        $('ov-devices-count').textContent = String(count);
        if (data.devicesError) {
            $('ov-devices-detail').textContent = 'USBMux unavailable';
        } else if (count === 0) {
            $('ov-devices-detail').textContent = 'No devices connected';
        } else {
            $('ov-devices-detail').textContent = data.devices.map((d) => d.name).join(', ');
        }

        const badge = $('nav-devices-count');
        badge.textContent = String(count);
        badge.hidden = count === 0;
    }

    function renderProject(ws, isMacOS) {
        $('input-workspace-path').value = ws.path;
        $('new-proj-parent').placeholder = ws.path;
        $('wrap-build-sim').hidden = !isMacOS;

        const pills = [];
        pills.push(`<span class="pill">${ws.hasPackageSwift ? 'Package.swift detected' : 'No Package.swift'}</span>`);
        if (ws.configError) {
            pills.push(`<span class="badge badge-error">xtool.yml error</span>`);
        } else if (ws.hasXToolConfig) {
            pills.push(`<span class="badge badge-ok">xtool.yml valid</span>`);
        } else {
            pills.push(`<span class="pill">Default config</span>`);
        }
        pills.push(`<span class="pill">IDE: ${escapeHtml(ws.lspStatus)}</span>`);
        if (ws.extensionCount > 0) {
            pills.push(`<span class="pill">${ws.extensionCount} extension(s)</span>`);
        }
        $('project-meta-pills').innerHTML = pills.join('');

        const cfgErr = $('project-config-error');
        if (ws.configError) {
            cfgErr.textContent = ws.configError;
            cfgErr.hidden = false;
        } else {
            cfgErr.hidden = true;
            cfgErr.textContent = '';
        }

        $('cfg-bundle-id').value = ws.bundleID || '';
        $('cfg-org-id').value = ws.orgID || '';
        $('cfg-product').value = ws.product || '';
        $('cfg-icon').value = ws.iconPath || '';
        $('cfg-info').value = ws.infoPath || '';
        $('cfg-entitlements').value = ws.entitlementsPath || '';
        $('cfg-skip-lsp').checked = Boolean(ws.skipLSP);

        const disableBuild = !ws.hasPackageSwift;
        $('btn-project-build').disabled = disableBuild;
        $('btn-project-run').disabled = disableBuild;
        $('btn-project-xcode').disabled = disableBuild;

        const artList = $('project-artifacts');
        if (!ws.artifacts || ws.artifacts.length === 0) {
            artList.innerHTML = '<p class="empty-state">No built artifacts found in xtool/ yet.</p>';
        } else {
            artList.innerHTML = ws.artifacts.map((art) => `
                <div class="list-row">
                    <div class="list-row-main">
                        <span class="list-row-title">${escapeHtml(art.name)}</span>
                        <span class="list-row-sub mono">${escapeHtml(art.formattedSize)} • ${escapeHtml(art.path)}</span>
                    </div>
                    <button class="btn btn-secondary btn-xs" type="button" data-inspect-artifact="${escapeHtml(art.path)}">Inspect</button>
                </div>
            `).join('');
            artList.querySelectorAll('[data-inspect-artifact]').forEach((btn) => {
                btn.addEventListener('click', () => inspectPath(btn.dataset.inspectArtifact));
            });
        }
    }

    async function inspectPath(targetPath) {
        if (!targetPath) return;
        $('input-inspect-path').value = targetPath;
        try {
            const report = await api('POST', '/api/inspect', { path: targetPath });
            const box = $('inspect-result');
            box.hidden = false;
            if (report.bundle) {
                const b = report.bundle;
                box.innerHTML = `
                    <div class="kv-grid">
                        <div class="kv-item"><span class="kv-key">Name</span><span class="kv-val">${escapeHtml(b.displayName || b.name || '—')}</span></div>
                        <div class="kv-item"><span class="kv-key">Bundle ID</span><span class="kv-val mono">${escapeHtml(b.bundleID || '—')}</span></div>
                        <div class="kv-item"><span class="kv-key">Version</span><span class="kv-val">${escapeHtml(b.version || '—')} ${b.buildVersion ? `(${escapeHtml(b.buildVersion)})` : ''}</span></div>
                        <div class="kv-item"><span class="kv-key">Size</span><span class="kv-val">${escapeHtml(b.formattedSize)}</span></div>
                        <div class="kv-item"><span class="kv-key">Minimum iOS</span><span class="kv-val">${escapeHtml(b.minimumOSVersion || '—')}</span></div>
                        <div class="kv-item"><span class="kv-key">Platforms</span><span class="kv-val">${escapeHtml((b.supportedPlatforms || []).join(', ') || '—')}</span></div>
                        <div class="kv-item"><span class="kv-key">Frameworks</span><span class="kv-val">${b.frameworks.length}</span></div>
                        <div class="kv-item"><span class="kv-key">Provisioning</span><span class="kv-val">${b.provisioning ? escapeHtml(b.provisioning.teamIdentifiers.join(', ')) : 'Unsigned / Ad-hoc'}</span></div>
                    </div>
                `;
            } else if (report.project) {
                const p = report.project;
                box.innerHTML = `
                    <div class="kv-grid">
                        <div class="kv-item"><span class="kv-key">Package</span><span class="kv-val">${escapeHtml(p.packageName || '—')}</span></div>
                        <div class="kv-item"><span class="kv-key">Bundle / Org ID</span><span class="kv-val mono">${escapeHtml(p.bundleID || p.orgID || 'com.example')}</span></div>
                        <div class="kv-item"><span class="kv-key">IDE / LSP</span><span class="kv-val">${escapeHtml(p.lspStatus)}</span></div>
                        <div class="kv-item"><span class="kv-key">Artifacts</span><span class="kv-val">${p.artifacts.length}</span></div>
                    </div>
                `;
            }
        } catch (err) {
            showToast(err.message, true);
        }
    }

    /* Devices */
    async function loadDevices() {
        const container = $('devices-list');
        try {
            const devices = await api('GET', '/api/devices');
            if (devices.length === 0) {
                container.innerHTML = '<p class="empty-state">No devices detected. Connect an iPhone or iPad via USB or Wi-Fi.</p>';
                $('device-detail-panel').hidden = true;
                return;
            }
            container.innerHTML = devices.map((dev) => `
                <button type="button" class="device-card${state.selectedDeviceUdid === dev.udid ? ' selected' : ''}" data-udid="${escapeHtml(dev.udid)}">
                    <div class="button-row" style="justify-content: space-between;">
                        <strong>${escapeHtml(dev.name)}</strong>
                        <span class="badge badge-neutral">${escapeHtml(dev.connectionType)}</span>
                    </div>
                    <span class="list-row-sub mono">${escapeHtml(dev.udid)}</span>
                </button>
            `).join('');

            container.querySelectorAll('.device-card').forEach((card) => {
                card.addEventListener('click', () => selectDevice(card.dataset.udid));
            });

            if (!state.selectedDeviceUdid || !devices.some((d) => d.udid === state.selectedDeviceUdid)) {
                selectDevice(devices[0].udid);
            }
        } catch (err) {
            container.innerHTML = `<p class="empty-state">${escapeHtml(err.message)}</p>`;
            $('device-detail-panel').hidden = true;
        }
    }

    async function selectDevice(udid) {
        state.selectedDeviceUdid = udid;
        document.querySelectorAll('.device-card').forEach((el) => {
            el.classList.toggle('selected', el.dataset.udid === udid);
        });
        $('device-detail-panel').hidden = false;
        $('dev-detail-udid').textContent = udid;
        $('dev-detail-grid').innerHTML = '<p class="empty-state">Loading device info...</p>';
        try {
            const info = await api('GET', `/api/devices/${encodeURIComponent(udid)}/info`);
            $('dev-detail-name').textContent = info.name;
            const entries = [
                ['Connection', info.connectionType],
                ['Device Class', info.deviceClass || '—'],
                ['Model', info.productType || '—'],
                ['OS Version', info.productVersion ? `${info.productVersion}${info.buildVersion ? ` (${info.buildVersion})` : ''}` : '—'],
                ['Architecture', info.cpuArchitecture || '—'],
                ['Battery', info.batteryLevel != null ? `${info.batteryLevel}%${info.isCharging ? ' (charging)' : ''}` : '—'],
            ];
            $('dev-detail-grid').innerHTML = entries.map(([k, v]) => `
                <div class="kv-item">
                    <span class="kv-key">${escapeHtml(k)}</span>
                    <span class="kv-val">${escapeHtml(v)}</span>
                </div>
            `).join('');
        } catch (err) {
            $('dev-detail-grid').innerHTML = `<p class="empty-state">${escapeHtml(err.message)}</p>`;
        }
    }

    async function loadDeviceApps() {
        if (!state.selectedDeviceUdid) return;
        const type = $('select-app-type').value;
        const query = $('input-app-filter').value.trim();
        const list = $('device-apps-list');
        list.innerHTML = '<p class="empty-state">Loading installed apps...</p>';
        try {
            const params = new URLSearchParams({ type });
            if (query) params.set('query', query);
            const apps = await api('GET', `/api/devices/${encodeURIComponent(state.selectedDeviceUdid)}/apps?${params}`);
            if (apps.length === 0) {
                list.innerHTML = '<p class="empty-state">No matching apps found.</p>';
                return;
            }
            list.innerHTML = apps.map((app) => `
                <div class="list-row">
                    <div class="list-row-main">
                        <span class="list-row-title">${escapeHtml(app.name)} ${app.version ? `<span class="list-row-sub">v${escapeHtml(app.version)}</span>` : ''}</span>
                        <span class="list-row-sub mono">${escapeHtml(app.bundleID)}</span>
                    </div>
                    <div class="button-row compact">
                        <button class="btn btn-secondary btn-xs" type="button" data-launch="${escapeHtml(app.bundleID)}">Launch</button>
                        <button class="btn btn-danger-subtle btn-xs" type="button" data-uninstall="${escapeHtml(app.bundleID)}">Uninstall</button>
                    </div>
                </div>
            `).join('');

            list.querySelectorAll('[data-launch]').forEach((btn) => {
                btn.addEventListener('click', async () => {
                    try {
                        await api('POST', `/api/devices/${encodeURIComponent(state.selectedDeviceUdid)}/launch`, {
                            bundleID: btn.dataset.launch,
                        });
                        showToast(`Launched ${btn.dataset.launch}`);
                    } catch (err) {
                        showToast(err.message, true);
                    }
                });
            });

            list.querySelectorAll('[data-uninstall]').forEach((btn) => {
                btn.addEventListener('click', async () => {
                    const id = btn.dataset.uninstall;
                    if (!confirm(`Uninstall ${id} from this device?`)) return;
                    try {
                        await api('POST', `/api/devices/${encodeURIComponent(state.selectedDeviceUdid)}/uninstall`, {
                            bundleID: id,
                        });
                        showToast(`Uninstalled ${id}`);
                        loadDeviceApps();
                    } catch (err) {
                        showToast(err.message, true);
                    }
                });
            });
        } catch (err) {
            list.innerHTML = `<p class="empty-state">${escapeHtml(err.message)}</p>`;
        }
    }

    /* Developer Services */
    function renderAuthPanel(auth) {
        $('ds-auth-summary').textContent = auth.loggedIn
            ? `${auth.label}${auth.detail ? ` — ${auth.detail}` : ''}`
            : 'Not signed in to Apple Developer Services.';
        $('btn-auth-logout').hidden = !auth.loggedIn;
        $('ds-login-hint').hidden = auth.loggedIn;
    }

    async function fetchDSResource(resource) {
        state.selectedDSResource = resource;
        const list = $('ds-items-list');
        list.innerHTML = `<p class="empty-state">Fetching ${escapeHtml(resource)}...</p>`;
        try {
            const items = await api('GET', `/api/ds/${encodeURIComponent(resource)}`);
            if (!items.length) {
                list.innerHTML = `<p class="empty-state">No ${escapeHtml(resource)} found.</p>`;
                return;
            }
            list.innerHTML = items.map((item) => `
                <div class="list-row">
                    <div class="list-row-main">
                        <span class="list-row-title">${escapeHtml(item.title)}</span>
                        ${item.subtitle ? `<span class="list-row-sub mono">${escapeHtml(item.subtitle)}</span>` : ''}
                    </div>
                    <div class="button-row compact">
                        ${(item.meta || []).map((m) => `<span class="pill">${escapeHtml(m)}</span>`).join('')}
                    </div>
                </div>
            `).join('');
        } catch (err) {
            list.innerHTML = `<p class="empty-state">${escapeHtml(err.message)}</p>`;
        }
    }

    /* Doctor */
    async function loadDoctor() {
        const list = $('doctor-checks-list');
        list.innerHTML = '<p class="empty-state">Running diagnostics...</p>';
        try {
            const report = await api('GET', '/api/doctor');
            state.doctor = report;
            $('doctor-subtitle').textContent = `${report.toolName} ${report.version} on ${report.platform}`;
            list.innerHTML = report.checks.map((chk) => `
                <div class="check-row">
                    <div class="check-body">
                        <span class="check-title">${escapeHtml(chk.name)}</span>
                        <span class="check-summary">${escapeHtml(chk.summary)}</span>
                        ${chk.detail ? `<span class="check-detail mono">${escapeHtml(chk.detail)}</span>` : ''}
                        ${chk.hint ? `<span class="check-hint">${escapeHtml(chk.hint)}</span>` : ''}
                    </div>
                    <span class="badge badge-${escapeHtml(chk.status)}">${escapeHtml(chk.status)}</span>
                </div>
            `).join('');
        } catch (err) {
            list.innerHTML = `<p class="empty-state">${escapeHtml(err.message)}</p>`;
        }
    }

    /* Jobs & Console */
    function openConsole(jobId = null) {
        $('console-drawer').hidden = false;
        if (jobId) state.selectedJobId = jobId;
        renderConsole();
    }

    async function refreshJobs() {
        try {
            const jobs = await api('GET', '/api/jobs');
            state.jobs = jobs;
            const hasRunning = jobs.some((j) => j.status === 'running');
            $('console-running-dot').hidden = !hasRunning;

            if (!state.selectedJobId && jobs.length > 0) {
                state.selectedJobId = jobs[0].id;
            }
            renderRecentJobs();
            renderConsole();

            if (hasRunning && !state.pollTimer) {
                state.pollTimer = setInterval(refreshJobs, 900);
            } else if (!hasRunning && state.pollTimer) {
                clearInterval(state.pollTimer);
                state.pollTimer = null;
                loadOverview();
            }
        } catch {
            // ignore transient polling error
        }
    }

    function renderRecentJobs() {
        const el = $('ov-recent-jobs');
        if (!state.jobs.length) {
            el.innerHTML = '<p class="empty-state">No tasks run yet.</p>';
            return;
        }
        el.innerHTML = state.jobs.slice(0, 6).map((job) => {
            const badgeClass = job.status === 'succeeded'
                ? 'badge-ok'
                : job.status === 'failed'
                    ? 'badge-error'
                    : job.status === 'running'
                        ? 'badge-warning'
                        : 'badge-neutral';
            return `
                <div class="list-row">
                    <div class="list-row-main">
                        <span class="list-row-title">${escapeHtml(job.title)}</span>
                        <span class="list-row-sub mono">${escapeHtml(job.commandSummary)}</span>
                    </div>
                    <div class="button-row compact">
                        <span class="badge ${badgeClass}">${escapeHtml(job.status)}</span>
                        <button class="btn btn-ghost btn-xs" type="button" data-open-job="${escapeHtml(job.id)}">Logs</button>
                    </div>
                </div>
            `;
        }).join('');

        el.querySelectorAll('[data-open-job]').forEach((btn) => {
            btn.addEventListener('click', () => openConsole(btn.dataset.openJob));
        });
    }

    function renderConsole() {
        const tabs = $('console-job-tabs');
        const output = $('console-output');
        const cancelBtn = $('btn-cancel-job');

        if (!state.jobs.length) {
            tabs.innerHTML = '<span class="console-tab active">Console</span>';
            output.textContent = 'No tasks executed yet. Run a build or deployment to view live output.';
            cancelBtn.hidden = true;
            return;
        }

        const current = state.jobs.find((j) => j.id === state.selectedJobId) || state.jobs[0];
        state.selectedJobId = current.id;

        tabs.innerHTML = state.jobs.slice(0, 6).map((job) => `
            <button type="button" class="console-tab${job.id === current.id ? ' active' : ''}" data-job-tab="${escapeHtml(job.id)}">
                ${escapeHtml(job.title)} (${escapeHtml(job.status)})
            </button>
        `).join('');

        tabs.querySelectorAll('[data-job-tab]').forEach((tab) => {
            tab.addEventListener('click', () => {
                state.selectedJobId = tab.dataset.jobTab;
                renderConsole();
            });
        });

        cancelBtn.hidden = current.status !== 'running';

        const header = `$ ${current.commandSummary}\n# cwd: ${current.workingDirectory}\n\n`;
        const lines = (current.logs || []).map((l) => l.text).join('\n');
        output.textContent = header + (lines || (current.status === 'running' ? 'Running...' : 'Finished with no output.'));
        output.scrollTop = output.scrollHeight;
    }

    /* Folder Browser Modal */
    async function openBrowserModal(initialPath = null) {
        $('modal-browse').hidden = false;
        await loadBrowsePath(initialPath || $('input-workspace-path').value || '');
    }

    async function loadBrowsePath(path) {
        const list = $('browse-entries');
        list.innerHTML = '<p class="empty-state" style="padding: 12px;">Loading...</p>';
        try {
            const query = path ? `?path=${encodeURIComponent(path)}` : '';
            const res = await api('GET', `/api/browse${query}`);
            state.browsePath = res.currentPath;
            state.browseParent = res.parentPath;
            $('browse-current-path').textContent = res.currentPath;
            $('btn-browse-up').disabled = !res.parentPath;

            if (!res.entries.length) {
                list.innerHTML = '<p class="empty-state" style="padding: 12px;">No subdirectories.</p>';
                return;
            }
            list.innerHTML = res.entries.map((entry) => `
                <button type="button" class="browse-entry" data-path="${escapeHtml(entry.path)}">
                    <span>${escapeHtml(entry.name)}</span>
                    ${entry.isProject ? '<span class="badge badge-ok">SwiftPM</span>' : ''}
                </button>
            `).join('');

            list.querySelectorAll('.browse-entry').forEach((btn) => {
                btn.addEventListener('click', () => loadBrowsePath(btn.dataset.path));
            });
        } catch (err) {
            showToast(err.message, true);
        }
    }

    /* Actions */
    async function triggerBuild() {
        try {
            const job = await api('POST', '/api/project/build', {
                configuration: state.buildConfig,
                ipa: $('chk-build-ipa').checked,
                sign: $('chk-build-sign').checked,
            });
            state.selectedJobId = job.id;
            openConsole(job.id);
            await refreshJobs();
            showToast(`Started ${job.title}`);
        } catch (err) {
            showToast(err.message, true);
        }
    }

    async function triggerClean(includeCache = false) {
        try {
            const res = await api('POST', '/api/project/clean', {
                includeProject: !includeCache,
                includeCache,
                dryRun: false,
            });
            showToast(`Cleaned ${res.formattedTotal}`);
            loadOverview();
            if (state.activeView === 'doctor') loadDoctor();
        } catch (err) {
            showToast(err.message, true);
        }
    }

    function wireEvents() {
        document.querySelectorAll('.nav-item').forEach((btn) => {
            btn.addEventListener('click', () => switchView(btn.dataset.view));
        });

        $('btn-menu').addEventListener('click', () => $('sidebar').classList.toggle('open'));
        $('btn-toggle-theme').addEventListener('click', () => {
            const next = document.documentElement.getAttribute('data-theme') === 'dark' ? 'light' : 'dark';
            applyTheme(next);
        });
        $('btn-toggle-console').addEventListener('click', () => {
            $('console-drawer').hidden = !$('console-drawer').hidden;
            if (!$('console-drawer').hidden) renderConsole();
        });
        $('btn-close-console').addEventListener('click', () => { $('console-drawer').hidden = true; });
        $('btn-open-console-from-ov').addEventListener('click', () => openConsole());
        $('btn-copy-logs').addEventListener('click', () => {
            copyText($('console-output').textContent, 'Console output copied.');
        });
        $('btn-cancel-job').addEventListener('click', async () => {
            if (!state.selectedJobId) return;
            await api('POST', `/api/jobs/${encodeURIComponent(state.selectedJobId)}/cancel`);
            showToast('Cancellation requested.');
            refreshJobs();
        });

        $('btn-refresh').addEventListener('click', () => {
            loadOverview();
            refreshJobs();
            if (state.activeView === 'doctor') loadDoctor();
            if (state.activeView === 'devices') loadDevices();
        });

        const openNewModal = () => {
            $('modal-new-project').hidden = false;
            $('new-proj-name').focus();
        };
        $('btn-new-project-top').addEventListener('click', openNewModal);
        $('qa-new-project').addEventListener('click', openNewModal);
        $('qa-build').addEventListener('click', () => {
            switchView('project');
            triggerBuild();
        });
        $('qa-doctor').addEventListener('click', () => {
            switchView('doctor');
            loadDoctor();
        });
        $('qa-clean').addEventListener('click', () => triggerClean(false));

        document.querySelectorAll('[data-close-modal]').forEach((btn) => {
            btn.addEventListener('click', () => {
                $(btn.dataset.closeModal).hidden = true;
            });
        });

        document.querySelectorAll('#new-proj-templates .template-card').forEach((card) => {
            card.addEventListener('click', () => {
                document.querySelectorAll('#new-proj-templates .template-card').forEach((c) => c.classList.remove('active'));
                card.classList.add('active');
                card.querySelector('input').checked = true;
            });
        });

        $('form-new-project').addEventListener('submit', async (e) => {
            e.preventDefault();
            const templateInput = document.querySelector('#new-proj-templates input:checked');
            try {
                const ws = await api('POST', '/api/project/new', {
                    name: $('new-proj-name').value.trim(),
                    orgID: $('new-proj-org').value.trim(),
                    bundleID: $('new-proj-bundle').value.trim() || null,
                    parentDirectory: $('new-proj-parent').value.trim() || null,
                    template: templateInput ? templateInput.value : 'basic',
                });
                $('modal-new-project').hidden = true;
                $('form-new-project').reset();
                $('new-proj-org').value = 'com.example';
                showToast(`Created project ${ws.packageName || ''}`);
                await loadOverview();
                switchView('project');
            } catch (err) {
                showToast(err.message, true);
            }
        });

        $('form-select-workspace').addEventListener('submit', async (e) => {
            e.preventDefault();
            try {
                const ws = await api('POST', '/api/project/select', {
                    path: $('input-workspace-path').value.trim(),
                });
                showToast(`Opened ${ws.path}`);
                state.doctor = null;
                await loadOverview();
            } catch (err) {
                showToast(err.message, true);
            }
        });

        $('btn-browse-workspace').addEventListener('click', () => openBrowserModal());
        $('btn-browse-up').addEventListener('click', () => {
            if (state.browseParent) loadBrowsePath(state.browseParent);
        });
        $('btn-browse-select').addEventListener('click', async () => {
            if (!state.browsePath) return;
            $('modal-browse').hidden = true;
            try {
                await api('POST', '/api/project/select', { path: state.browsePath });
                state.doctor = null;
                await loadOverview();
                showToast(`Workspace set to ${state.browsePath}`);
            } catch (err) {
                showToast(err.message, true);
            }
        });

        document.querySelectorAll('[data-config]').forEach((btn) => {
            btn.addEventListener('click', () => {
                state.buildConfig = btn.dataset.config;
                document.querySelectorAll('[data-config]').forEach((b) => b.classList.toggle('active', b === btn));
            });
        });

        $('btn-project-build').addEventListener('click', triggerBuild);
        $('btn-project-run').addEventListener('click', async () => {
            try {
                const job = await api('POST', '/api/project/run', {
                    configuration: state.buildConfig,
                    udid: state.selectedDeviceUdid,
                    simulator: $('chk-build-sim').checked,
                });
                state.selectedJobId = job.id;
                openConsole(job.id);
                await refreshJobs();
                showToast('Started Build & Run');
            } catch (err) {
                showToast(err.message, true);
            }
        });
        $('btn-project-xcode').addEventListener('click', async () => {
            try {
                const job = await api('POST', '/api/project/xcode');
                state.selectedJobId = job.id;
                openConsole(job.id);
                await refreshJobs();
                showToast('Generating Xcode project...');
            } catch (err) {
                showToast(err.message, true);
            }
        });
        $('btn-project-clean').addEventListener('click', () => triggerClean(false));

        $('form-project-config').addEventListener('submit', async (e) => {
            e.preventDefault();
            try {
                await api('POST', '/api/project/config', {
                    bundleID: $('cfg-bundle-id').value.trim() || null,
                    orgID: $('cfg-org-id').value.trim() || null,
                    product: $('cfg-product').value.trim() || null,
                    iconPath: $('cfg-icon').value.trim() || null,
                    infoPath: $('cfg-info').value.trim() || null,
                    entitlementsPath: $('cfg-entitlements').value.trim() || null,
                    skipLSP: $('cfg-skip-lsp').checked,
                });
                showToast('Saved xtool.yml');
                await loadOverview();
            } catch (err) {
                showToast(err.message, true);
            }
        });

        $('form-inspect-bundle').addEventListener('submit', (e) => {
            e.preventDefault();
            inspectPath($('input-inspect-path').value.trim());
        });

        $('btn-refresh-devices').addEventListener('click', loadDevices);
        $('btn-load-apps').addEventListener('click', loadDeviceApps);
        $('select-app-type').addEventListener('change', loadDeviceApps);
        $('form-install-ipa').addEventListener('submit', async (e) => {
            e.preventDefault();
            if (!state.selectedDeviceUdid) return;
            try {
                const job = await api('POST', `/api/devices/${encodeURIComponent(state.selectedDeviceUdid)}/install`, {
                    path: $('input-install-path').value.trim(),
                });
                state.selectedJobId = job.id;
                openConsole(job.id);
                await refreshJobs();
                showToast('Installation started');
            } catch (err) {
                showToast(err.message, true);
            }
        });

        $('btn-copy-login-cmd').addEventListener('click', () => {
            copyText('devxtool auth login', 'Copied `devxtool auth login`');
        });
        $('btn-auth-logout').addEventListener('click', async () => {
            if (!confirm('Log out of Apple Developer Services?')) return;
            try {
                await api('POST', '/api/auth/logout', { reset2FA: false });
                showToast('Logged out');
                await loadOverview();
            } catch (err) {
                showToast(err.message, true);
            }
        });

        document.querySelectorAll('#ds-tabs .seg-btn').forEach((btn) => {
            btn.addEventListener('click', () => {
                document.querySelectorAll('#ds-tabs .seg-btn').forEach((b) => b.classList.toggle('active', b === btn));
                fetchDSResource(btn.dataset.ds);
            });
        });
        $('btn-ds-refresh').addEventListener('click', () => fetchDSResource(state.selectedDSResource));

        $('btn-run-doctor').addEventListener('click', loadDoctor);
        $('btn-clean-cache').addEventListener('click', () => triggerClean(true));
    }

    async function copyText(text, successMsg) {
        try {
            await navigator.clipboard.writeText(text);
            showToast(successMsg);
        } catch {
            const area = document.createElement('textarea');
            area.value = text;
            area.style.position = 'fixed';
            area.style.opacity = '0';
            document.body.appendChild(area);
            area.select();
            document.execCommand('copy');
            area.remove();
            showToast(successMsg);
        }
    }

    initTheme();
    wireEvents();
    loadOverview();
    refreshJobs();
})();
