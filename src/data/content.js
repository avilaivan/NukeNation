// Contenido editable de la web: reglas, beneficios VIP, FAQ
const RULES = [
  { title: 'Prohibido el uso de hacks o programas externos', text: 'Está prohibido utilizar programas, scripts, macros, configuraciones, modificaciones o herramientas que otorguen ventajas injustas. Incluye aimbot, wallhack, ESP, triggerbot, speedhack, bunnyhop automático, no recoil, no spread y similares. La administración podrá sancionar cualquier método que considere una ventaja injusta, aunque no esté expresamente mencionado. Toda trampa será sancionada con ban permanente.', severe: true },
  { title: 'Respeto ante todo', text: 'No se toleran insultos graves, discriminación, amenazas, acoso, conductas tóxicas excesivas ni comportamientos destinados a generar conflictos. Las bromas entre usuarios con confianza mutua no serán sancionadas siempre que no afecten a terceros.' },
  { title: 'No al spam', text: 'Está prohibido realizar spam o flood mediante chat, micrófono, radio, comandos o cualquier otro medio disponible dentro del servidor.' },
  { title: 'No promociones otros servidores o comunidades', text: 'No está permitida la publicidad de servidores, comunidades, grupos, páginas web, redes sociales o proyectos ajenos a Nuke Nation sin autorización previa.' },
  { title: 'Uso del micrófono', text: 'Está permitido siempre que se utilice de forma responsable. No se permite gritar, saturar el micrófono, reproducir música o sonidos molestos.' },
  { title: 'Reportes y denuncias', text: 'Si observás una infracción, realizá un reporte mediante Discord o usando !report. Siempre que sea posible, adjuntá pruebas. Los reportes falsos también podrán ser sancionados.' },
  { title: 'Respeto a los administradores', text: 'Las decisiones del staff deben respetarse. Si considerás que una decisión fue incorrecta, podés reclamar por los canales correspondientes de forma respetuosa.' },
  { title: 'Prohibido aprovechar bugs o errores', text: 'No está permitido utilizar fallos, glitches o bugs para obtener ventajas. Esto incluye acceder a zonas no permitidas, salir de los límites del mapa o aprovechar errores del servidor o del juego.' },
  { title: 'Prohibido dar información desde espectador', text: 'Los jugadores en espectador o fuera de la ronda no podrán proporcionar información a quienes continúen jugando.' },
  { title: 'Prohibido perjudicar intencionalmente a tu equipo', text: 'No se permite realizar teamkill intencional, bloquear compañeros, sabotear rondas, ayudar al equipo enemigo o cualquier acción destinada a perjudicar a tu equipo.' },
  { title: 'Uso correcto del nombre de jugador', text: 'No se permiten nombres ofensivos, discriminatorios, que suplanten a miembros del staff o que busquen engañar a otros usuarios.' },
  { title: 'La administración se reserva el derecho de actuar', text: 'Podrá aplicar sanciones ante cualquier comportamiento que considere perjudicial para la comunidad, incluso si no está expresamente detallado en estas reglas.' },
  { title: 'Uso de cuentas', text: 'Se recomienda jugar con la cuenta principal. No está permitido el uso de multicuentas para evadir sanciones, ocultar identidad u obtener ventajas. Todos los jugadores deberán mantener su perfil de Steam en modo público.' },
];

const RULES_FOOTER = 'Estas reglas aplican a todos los servidores de Nuke Nation, incluyendo Counter-Strike: Source, Counter-Strike: Global Offensive, servidores (PUB), (MIX), eventos especiales y cualquier modalidad presente o futura de la comunidad.';

// icon: nombre del icono SVG en views/partials/icons.ejs
const VIP_BENEFITS = [
  { icon: 'slot', title: 'Reserva de slot', text: 'Entrás aunque el server esté lleno.' },
  { icon: 'palette', title: 'Colores de chat', text: 'Color de chat, nombre, tag y tag personalizado.', module: 'ccc' },
  { icon: 'grenade', title: 'Skins de granadas', text: 'Modelos exclusivos para tus granadas.', module: 'grenadeskins' },
  { icon: 'bolt', title: 'Disparo eléctrico', text: 'Rayos eléctricos en cada impacto.', module: 'electro' },
  { icon: 'discord', title: 'Discord VIP', text: 'Canales exclusivos + tag VIP en Discord.' },
  { icon: 'splash', title: 'Paintball', text: 'Tus balas dejan manchas de pintura.', module: 'paintball' },
  { icon: 'trail', title: 'Custom Trail', text: 'Estelas con más de 200 texturas.', module: 'trails2' },
  { icon: 'scope', title: 'Láser AWP', text: 'Mira láser de color en la AWP.', module: 'laserawp' },
  { icon: 'smoke', title: 'Smoke Colors', text: 'Humo de color a elección.', module: 'smoke' },
  { icon: 'neon', title: 'Neón', text: 'Luz de neón debajo de tu jugador.', module: 'neon' },
  { icon: 'comet', title: 'Grenade Trails', text: 'Estela de color al lanzar granadas.', module: 'grenadetrails' },
  { icon: 'chat', title: 'VIP Chat', text: 'Chat privado entre VIPs.' },
  { icon: 'laser', title: 'Disparo Láser', text: 'Tracers de colores en tus disparos.', module: 'tracers' },
];

const FAQ = [
  { q: '¿Cómo recibo el VIP?', a: 'Iniciás sesión con Steam, comprás y el sistema te da de alta automáticamente en la base de datos del servidor apenas se aprueba el pago. Si estás jugando, reconectate (retry en consola) para que se active.' },
  { q: '¿Puedo comprar varios meses juntos?', a: 'Cada compra es de 1 mes. Si querés más tiempo, hacé varias compras: cada una suma 31 días a tu vencimiento actual.' },
  { q: '¿Qué pasa si ya soy VIP?', a: 'Los días nuevos se suman a los que te quedan. Nunca perdés tiempo.' },
  { q: '¿Cómo cambio mis efectos?', a: 'Desde tu perfil, en la sección "Mi VIP", podés activar/desactivar cada módulo y elegir colores, estelas y paintball. Los cambios se aplican al reconectarte al servidor.' },
  { q: '¿Qué medios de pago aceptan?', a: 'Desde Argentina pagás en pesos con Mercado Pago (tarjeta de crédito, débito o dinero en cuenta) y el VIP se activa solo. Desde el exterior cuesta US$ 3: abrí un ticket en nuestro Discord y el staff te pasa cómo pagar.' },
  { q: '¿Tengo que tener el perfil de Steam público?', a: 'Sí, es requisito de las reglas del servidor y nos permite mostrar tu perfil correctamente.' },
];

module.exports = { RULES, RULES_FOOTER, VIP_BENEFITS, FAQ };
