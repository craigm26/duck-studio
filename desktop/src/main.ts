import './theme/palette.css';
import './theme/app.css';
import { mount } from 'svelte';
import App from './App.svelte';
import { app } from './lib/app.svelte';

document.documentElement.dataset.appearance = app.appearance;

export default mount(App, { target: document.getElementById('app')! });
