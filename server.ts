import express from 'express';
import { createServer } from 'http';
import { WebSocketServer, WebSocket } from 'ws';
import { createServer as createViteServer } from 'vite';
import path from 'path';
import { fileURLToPath } from 'url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

async function startServer() {
  const app = express();
  const httpServer = createServer(app);
  const wss = new WebSocketServer({ server: httpServer });

  const PORT = 3000;

  // Mock Logistics Data & Broadcast
  let logisticsStatus = {
    shipmentId: '#TZA-9921',
    status: 'In Transit',
    location: 'En route to Arusha Hub',
    percentage: 65,
    timestamp: new Date().toLocaleTimeString()
  };

  const statuses = ['In Transit', 'Near Arusha', 'Sorting at Hub', 'Out for Delivery', 'Delivered'];
  const locations = ['Manyara Region', 'Arusha Outskirts', 'Arusha Central Hub', 'Kilombero Sector', 'Final Destination'];
  let currentIdx = 0;

  // Broadcast function
  const broadcast = (data: any) => {
    const payload = JSON.stringify(data);
    wss.clients.forEach((client) => {
      if (client.readyState === WebSocket.OPEN) {
        client.send(payload);
      }
    });
  };

  // Simulate updates every 15 seconds
  setInterval(() => {
    currentIdx = (currentIdx + 1) % statuses.length;
    logisticsStatus = {
      ...logisticsStatus,
      status: statuses[currentIdx],
      location: locations[currentIdx],
      percentage: Math.min(100, 65 + (currentIdx * 8)),
      timestamp: new Date().toLocaleTimeString()
    };
    
    broadcast({
      type: 'LOGISTICS_UPDATE',
      data: logisticsStatus
    });

    // Also simulate a contract status change occasionally
    if (Math.random() > 0.7) {
      broadcast({
        type: 'CONTRACT_ALERT',
        data: {
          id: 'c1',
          title: 'Rice Supply',
          newStatus: 'Active',
          message: 'Contract #c1 has been verified and is now Active.'
        }
      });
    }
  }, 15000);

  wss.on('connection', (ws) => {
    console.log('New client connected');
    // Send initial state
    ws.send(JSON.stringify({
      type: 'INIT',
      data: { logisticsStatus }
    }));

    ws.on('message', (message) => {
      console.log(`Received message: ${message}`);
    });
  });

  // API Routes
  app.use(express.json());

  app.post('/api/feedback', (req, res) => {
    const { feedback, user } = req.body;
    console.log(`[FEEDBACK RECEIVED] from ${user}: ${feedback}`);
    // In a real app, this would be saved to a database or sent to an email service
    res.json({ status: 'success', message: 'Feedback logged successfully' });
  });

  app.get('/api/health', (req, res) => {
    res.json({ status: 'ok' });
  });

  // Vite integration
  if (process.env.NODE_ENV !== 'production') {
    const vite = await createViteServer({
      server: { middlewareMode: true },
      appType: 'spa',
    });
    app.use(vite.middlewares);
  } else {
    const distPath = path.join(process.cwd(), 'dist');
    app.use(express.static(distPath));
    app.get('*', (req, res) => {
      res.sendFile(path.join(distPath, 'index.html'));
    });
  }

  httpServer.listen(PORT, '0.0.0.0', () => {
    console.log(`Server running on http://localhost:${PORT}`);
  });
}

startServer();
