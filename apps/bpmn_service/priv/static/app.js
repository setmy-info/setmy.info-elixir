/*
 * bpmn_service page: Vue 3 and Vue Router from their global builds, hash history,
 * each page a component over a <template id> of index.html. The JWT is kept in
 * sessionStorage (this tab only) and sent as the bearer token of every call.
 */
(function () {
    "use strict";

    const { createApp, reactive } = Vue;
    const { createRouter, createWebHashHistory } = VueRouter;

    const TOKEN_KEY = "bpmn_service.token";

    const store = reactive({
        token: sessionStorage.getItem(TOKEN_KEY) || "",
        me: null,
        error: ""
    });

    async function api(method, path, body) {
        store.error = "";
        const headers = { "accept": "application/json" };
        if (store.token) {
            headers["authorization"] = "Bearer " + store.token;
        }
        if (body !== undefined) {
            headers["content-type"] = "application/json";
        }
        let response;
        try {
            response = await fetch(path, {
                method: method,
                headers: headers,
                body: body === undefined ? undefined : JSON.stringify(body)
            });
        } catch (failure) {
            store.error = "The service does not answer: " + failure.message;
            throw failure;
        }
        const text = await response.text();
        let data = null;
        try {
            data = text ? JSON.parse(text) : null;
        } catch (ignored) {
            data = { error: text };
        }
        if (!response.ok) {
            const reason = data && (data.message || data.error) ? (data.message || data.error) : response.statusText;
            store.error = response.status + ": " + (response.status === 401 ? "a valid token is needed" : reason);
            throw new Error(store.error);
        }
        return data;
    }

    async function loadMe() {
        if (!store.token) {
            store.me = null;
            store.error = "Paste a JWT bearer token into the Token field (smi-jwt-create --roles user --tenant t1).";
            return;
        }
        try {
            store.me = await api("GET", "/api/me");
        } catch (ignored) {
            store.me = null;
        }
    }

    function time(value) {
        return value ? new Date(value).toLocaleString() : "";
    }

    function pretty(value) {
        return JSON.stringify(value || {}, null, 2);
    }

    function parseObject(json) {
        const text = (json || "").trim();
        if (text === "") {
            return {};
        }
        const value = JSON.parse(text);
        if (value === null || typeof value !== "object" || Array.isArray(value)) {
            throw new Error("the variables must be a JSON object");
        }
        return value;
    }

    const helpers = { time: time, pretty: pretty };

    const TasksPage = {
        template: "#tasks-page",
        data: function () {
            return { store: store, tasks: [], all: false };
        },
        methods: Object.assign({
            load: async function () {
                const scope = this.all ? "?scope=all" : "";
                this.tasks = await api("GET", "/api/bpmn/tasks" + scope).catch(function () { return []; });
            },
            open: function (task) {
                this.$router.push("/tasks/" + task.id);
            }
        }, helpers),
        mounted: function () {
            this.load();
        }
    };

    const TaskPage = {
        template: "#task-page",
        props: ["id"],
        data: function () {
            return { store: store, task: null, values: {}, json: "{}" };
        },
        methods: Object.assign({
            load: async function () {
                const task = await api("GET", "/api/bpmn/tasks/" + this.id).catch(function () { return null; });
                const values = {};
                if (task) {
                    task.form.forEach(function (field) {
                        values[field.id] = field.type === "boolean" ? String(field.default) === "true" : (field.default || "");
                    });
                }
                this.values = values;
                this.task = task;
            },
            numeric: function (field) {
                return field.type === "long" || field.type === "integer" || field.type === "number";
            },
            act: async function (action) {
                const task = await api("POST", "/api/bpmn/tasks/" + this.id + "/" + action).catch(function () { return null; });
                if (task) {
                    this.task = task;
                }
            },
            complete: async function () {
                let variables;
                try {
                    variables = this.task.form.length > 0 ? this.formVariables() : parseObject(this.json);
                } catch (failure) {
                    store.error = failure.message;
                    return;
                }
                const task = await api("POST", "/api/bpmn/tasks/" + this.id + "/complete", { variables: variables })
                    .catch(function () { return null; });
                if (task) {
                    this.$router.push("/tasks");
                }
            },
            formVariables: function () {
                const values = this.values;
                const variables = {};
                const self = this;
                this.task.form.forEach(function (field) {
                    const value = values[field.id];
                    variables[field.id] = self.numeric(field) && value !== "" ? Number(value) : value;
                });
                return variables;
            }
        }, helpers),
        mounted: function () {
            this.load();
        }
    };

    const ProcessesPage = {
        template: "#processes-page",
        data: function () {
            return { store: store, definitions: [], selected: null, businessKey: "", json: "{}" };
        },
        methods: {
            load: async function () {
                this.definitions = await api("GET", "/api/bpmn/definitions").catch(function () { return []; });
            },
            select: function (definition) {
                this.selected = definition;
                this.businessKey = "";
                this.json = "{}";
            },
            start: async function () {
                let variables;
                try {
                    variables = parseObject(this.json);
                } catch (failure) {
                    store.error = failure.message;
                    return;
                }
                const body = { key: this.selected.key, variables: variables };
                if (this.businessKey) {
                    body.businessKey = this.businessKey;
                }
                const instance = await api("POST", "/api/bpmn/instances", body).catch(function () { return null; });
                if (instance) {
                    this.$router.push("/instances/" + instance.id);
                }
            }
        },
        mounted: function () {
            this.load();
        }
    };

    const InstancesPage = {
        template: "#instances-page",
        data: function () {
            return {
                store: store,
                instances: [],
                status: "",
                statuses: ["active", "suspended", "incident", "completed", "terminated", "failed"]
            };
        },
        methods: Object.assign({
            load: async function () {
                const query = this.status ? "?status=" + encodeURIComponent(this.status) : "";
                this.instances = await api("GET", "/api/bpmn/instances" + query).catch(function () { return []; });
            },
            open: function (instance) {
                this.$router.push("/instances/" + instance.id);
            }
        }, helpers),
        mounted: function () {
            this.load();
        }
    };

    const InstancePage = {
        template: "#instance-page",
        props: ["id"],
        data: function () {
            return { store: store, instance: null, timer: null };
        },
        computed: {
            ended: function () {
                return ["completed", "terminated", "failed"].indexOf(this.instance.status) >= 0;
            }
        },
        methods: Object.assign({
            load: async function () {
                const instance = await api("GET", "/api/bpmn/instances/" + this.id).catch(function () { return null; });
                if (instance) {
                    this.instance = instance;
                }
            },
            act: async function (action) {
                if (action === "terminate" && !window.confirm("Terminate this instance?")) {
                    return;
                }
                await api("POST", "/api/bpmn/instances/" + this.id + "/" + action).catch(function () { return null; });
                this.load();
            },
            retry: async function (step) {
                await api("POST", "/api/bpmn/steps/" + step.id + "/retry").catch(function () { return null; });
                this.load();
            },
            openTask: function (task) {
                this.$router.push("/tasks/" + task.id);
            }
        }, helpers),
        mounted: function () {
            const self = this;
            this.load();
            // Steps run in the background: follow them while the page is open.
            this.timer = window.setInterval(function () {
                if (self.instance && !self.ended) {
                    self.load();
                }
            }, 3000);
        },
        unmounted: function () {
            window.clearInterval(this.timer);
        }
    };

    const AdminPage = {
        template: "#admin-page",
        data: function () {
            return { store: store, lifecycle: null, engine: null, reason: "", xml: "", deployed: null, timer: null };
        },
        methods: Object.assign({
            load: async function () {
                if (store.me && store.me.operator) {
                    this.lifecycle = await api("GET", "/api/lifecycle").catch(function () { return null; });
                }
                if (store.me && store.me.admin) {
                    this.engine = await api("GET", "/api/bpmn/engine").catch(function () { return null; });
                }
            },
            prepare: async function () {
                const lifecycle = await api("POST", "/api/lifecycle/prepare-shutdown", { reason: this.reason })
                    .catch(function () { return null; });
                this.after(lifecycle);
            },
            cancel: async function () {
                this.after(await api("POST", "/api/lifecycle/cancel-shutdown").catch(function () { return null; }));
            },
            shutdown: async function () {
                if (!window.confirm("Stop the service now? Running steps are drained first.")) {
                    return;
                }
                this.after(await api("POST", "/api/lifecycle/shutdown").catch(function () { return null; }));
            },
            after: function (lifecycle) {
                if (lifecycle) {
                    this.lifecycle = lifecycle;
                }
                loadMe();
                this.load();
            },
            readFile: function (event) {
                const file = event.target.files[0];
                const self = this;
                if (file) {
                    file.text().then(function (text) { self.xml = text; });
                }
            },
            deploy: async function () {
                this.deployed = await api("POST", "/api/bpmn/definitions", { xml: this.xml }).catch(function () { return null; });
            },
            counts: function (counts) {
                return Object.keys(counts || {}).map(function (key) { return key + " " + counts[key]; }).join(", ") || "none";
            }
        }, helpers),
        mounted: function () {
            const self = this;
            this.load();
            this.timer = window.setInterval(function () { self.load(); }, 5000);
        },
        unmounted: function () {
            window.clearInterval(this.timer);
        }
    };

    const router = createRouter({
        history: createWebHashHistory(),
        routes: [
            { path: "/", redirect: "/tasks" },
            { path: "/tasks", component: TasksPage },
            { path: "/tasks/:id", component: TaskPage, props: true },
            { path: "/processes", component: ProcessesPage },
            { path: "/instances", component: InstancesPage },
            { path: "/instances/:id", component: InstancePage, props: true },
            { path: "/admin", component: AdminPage },
            { path: "/:pathMatch(.*)*", redirect: "/tasks" }
        ]
    });

    const app = createApp({
        data: function () {
            return { store: store };
        },
        methods: {
            tokenChanged: async function () {
                if (store.token) {
                    sessionStorage.setItem(TOKEN_KEY, store.token);
                } else {
                    sessionStorage.removeItem(TOKEN_KEY);
                }
                await loadMe();
                // The pages load with the new token.
                const current = router.currentRoute.value.fullPath;
                router.replace("/").then(function () { router.replace(current); });
            }
        }
    });

    loadMe();
    // The phase can change (an operator prepares a shutdown): follow it.
    window.setInterval(function () {
        if (store.token) {
            loadMe();
        }
    }, 15000);

    app.use(router);
    app.mount("#app");
})();
