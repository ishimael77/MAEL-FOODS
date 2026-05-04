/**
 * @license
 * SPDX-License-Identifier: Apache-2.0
 */

import React, { useState, useMemo, useEffect } from 'react';
import { 
  Bell, 
  CheckCircle2, 
  ChevronRight, 
  LayoutGrid, 
  Leaf, 
  MapPin, 
  Package, 
  Search, 
  Store, 
  Truck, 
  User, 
  Wheat, 
  Zap,
  ClipboardList,
  Filter,
  ArrowUpDown,
  Plus,
  X,
  Edit2,
  Calendar,
  Layers,
  MoreVertical,
  ArrowRight,
  Share2,
  Printer,
  Mail,
  Link,
  Check,
  TrendingUp,
  Download,
  Receipt,
  Monitor,
  Settings,
  LogOut,
  BarChart as BarChartIcon,
  PieChart as PieChartIcon,
  TrendingDown,
  MessageSquare,
  Send,
  ShieldCheck,
  Users,
  ExternalLink,
  Sparkles,
  Bot
} from 'lucide-react';
import { motion, AnimatePresence } from 'motion/react';
import { 
  BarChart, 
  Bar, 
  XAxis, 
  YAxis, 
  CartesianGrid, 
  Tooltip, 
  Legend, 
  ResponsiveContainer, 
  LineChart, 
  Line,
  AreaChart,
  Area,
  Cell,
  PieChart, 
  Pie 
} from 'recharts';
import { 
  generateContractDetails, 
  getLogisticsInsight, 
  aiAssistantChat 
} from './services/geminiService';
import { 
  auth, 
  db, 
  signInWithPopup, 
  googleProvider, 
  onAuthStateChanged, 
  collection, 
  query, 
  where, 
  onSnapshot, 
  doc, 
  getDoc, 
  setDoc,
  Timestamp,
  handleFirestoreError,
  OperationType,
  FirebaseUser
} from './lib/firebase';

// Types
type ContractStatus = 'Pending' | 'Active' | 'Completed' | 'Cancelled';
type SupplyType = 'Grains' | 'Produce' | 'Protein';
type Role = 'Admin' | 'Buyer' | 'Supplier';

interface UserSim {
  id: string;
  name: string;
  email: string;
  role: Role;
  status: 'Active' | 'Inactive';
}

interface Business {
  name: string;
  manager: string;
  type: string;
  location: string;
  avatar: string;
  role: Role;
}

interface Product {
  id: string;
  name: string;
  location: string;
  price: string;
  discount: string;
  badge: string;
  image: string;
  icon: React.ReactNode;
}

interface Contract {
  id: string;
  title: string;
  supplier: string;
  type: SupplyType;
  status: ContractStatus;
  amount: number;
  unit: string;
  totalValue: number;
  startDate: string;
  endDate: string;
  progress: number;
}

const PRODUCTS: Product[] = [
  {
    id: '1',
    name: 'Premium Mbeya Rice (50kg sack)',
    location: 'Direct from Mbeya Highlands',
    price: '145,000',
    discount: '15%',
    badge: 'Harvested Today',
    image: 'https://lh3.googleusercontent.com/aida-public/AB6AXuC0Zd8RIoTUZh9TTiKAtzhLneedf6dBNsnit1iT8JDv_gRFzSqoZTi_7LoD6T56g3Tj8JKKqqLUhV9WOzLk3frAj_j6bLCqbAWmPi4ATaiwD7W2ATyinEorzjr-RZfDEtyPYqhvjFd142xZj5QInhi9zZWAGxvxOn4VcT_LlV7Au2EcuBe1V-aSER1K1G5gFIhaTd7erKwcBIpOooIcFhHS3TfCw5KM_ypCDcGFsT0s34Nl-UrOFjzGjSS-oE-3FgfwTQfwhs6WhtE',
    icon: <CheckCircle2 className="w-4 h-4 text-primary" />
  },
  {
    id: '2',
    name: 'Farm-Fresh Eggs (10 Trays)',
    location: 'Express Cold Delivery',
    price: '85,000',
    discount: '10%',
    badge: 'High Demand',
    image: 'https://lh3.googleusercontent.com/aida-public/AB6AXuC_b5ka4oMb4XNPlPGxANwUUVb4O_5f6XuT5Y4q5-rw7PiI8onYw-jEnIkrzXg6dwtzeZSx1sBIrJx70RD3UZBOGLEzgzk7P50RMOoPBYRYd7CZGyCx9oUIEixMLFk5aqF9kuACpF-nZ2fRw0uaZ46i_qg6BH4vsOQxVWlikBkYOL1bfwYf3a4GFSZZEKcwZ5IZtfN8VrlA4AjsH1y9I5UhXaajcmJAT53XxVkkCgR9SJjaVgholQ6DifqkkFlnxRnAyrnF5aQIow',
    icon: <Zap className="w-4 h-4 text-primary" />
  },
  {
    id: '3',
    name: 'Onion Crate (50kg)',
    location: 'Arusha Regional Hub',
    price: '92,000',
    discount: '18%',
    badge: 'Limited Stock',
    image: 'https://lh3.googleusercontent.com/aida-public/AB6AXuBV-HuyokMmPF2gYUbxAZiYvohrP9y4rEwgbgxFXm4JxOIzr6uiW8t4hQjf5v3Zmrcioz_eXFZwZM2TAiGrGj-oVnAFbpgBGxUYNkQfGeqMee8S3OkiFQilb9b7TrRcNREo9x7siosE5LBwQNYp2fet-21mD_j80GtnaWolcJ1Nx1wlujXzD3LMjRztwTkjwFv14wM_l2lTJHn17aAMql79REgTe9grtF5On6S7XfLGCHwZGLQ_QLuoN0bbr90tuP-H8gtaZ4zJ15w',
    icon: <Truck className="w-4 h-4 text-primary" />
  }
];

const INITIAL_CONTRACTS: Contract[] = [
  {
    id: 'c1',
    title: 'Quarterly Rice Supply',
    supplier: 'Mbeya Agrik Ltd',
    type: 'Grains',
    status: 'Active',
    amount: 500,
    unit: 'sacks',
    totalValue: 72500000,
    startDate: '2024-03-01',
    endDate: '2024-06-01',
    progress: 65,
  },
  {
    id: 'c2',
    title: 'Monthly Egg Distribution',
    supplier: 'Arusha Poultry Hub',
    type: 'Protein',
    status: 'Pending',
    amount: 2000,
    unit: 'trays',
    totalValue: 17000000,
    startDate: '2024-04-15',
    endDate: '2024-05-15',
    progress: 0,
  },
  {
    id: 'c3',
    title: 'Annual Onion Sourcing',
    supplier: 'Regional Vegetable Co.',
    type: 'Produce',
    status: 'Completed',
    amount: 1200,
    unit: 'crates',
    totalValue: 110400000,
    startDate: '2023-01-01',
    endDate: '2023-12-31',
    progress: 100,
  }
];

const CATEGORIES = [
  { id: 'all', label: 'All Supply', icon: <LayoutGrid className="w-4 h-4" /> },
  { id: 'grains', label: 'Grains', icon: <Wheat className="w-4 h-4" /> },
  { id: 'produce', label: 'Produce', icon: <Leaf className="w-4 h-4" /> },
  { id: 'protein', label: 'Protein', icon: <Package className="w-4 h-4" /> }
];

const PAYMENTS = [
  { id: '#INV-2023-098', date: 'Oct 15, 2023', amount: 2450000, status: 'Paid' },
  { id: '#INV-2023-097', date: 'Oct 01, 2023', amount: 1820000, status: 'Paid' },
  { id: '#INV-2023-096', date: 'Sep 15, 2023', amount: 4120000, status: 'Pending' },
];

const INITIAL_USERS: UserSim[] = [
  { id: 'u1', name: 'Sarah Juma', email: 'sarah@maelfoods.com', role: 'Admin', status: 'Active' },
  { id: 'u2', name: 'John Doe', email: 'john@supplier.tz', role: 'Supplier', status: 'Active' },
  { id: 'u3', name: 'Jane Smith', email: 'jane@buyer.co', role: 'Buyer', status: 'Active' },
  { id: 'u4', name: 'Abebe Bikila', email: 'abebe@logistics.et', role: 'Buyer', status: 'Inactive' },
];

// Initial State with Persistence
const getInitialContracts = (): Contract[] => {
  const saved = localStorage.getItem('mael_contracts');
  if (saved) return JSON.parse(saved);
  return INITIAL_CONTRACTS;
};

const getInitialBusiness = (): Business => {
  const saved = localStorage.getItem('mael_business');
  if (saved) return JSON.parse(saved);
  return {
    name: 'MAEL Foods',
    manager: 'Sarah Juma',
    type: 'Agro-Logistics Procurement',
    location: 'Arusha, TZ',
    avatar: 'https://lh3.googleusercontent.com/aida-public/AB6AXuArhfJ-BSTGwun4kEE2P1oHARGYXp1kKAQl9oFhBJ-BdcoQ68qF0DsX-0wAt3HSBhiBB2WnTTMdz0ikWXMoyYWOdti9kHbW6as_h0dvDhMnJum6zDgDMOhKvzaaCoNHid_GY0c4XQdZ5awUmTz7dNPWc-hVsgoQQGLCZtPGGVgYM60h62R8Tj011H9J_BGiqCdwWVwgcuZbhgy_FDQHvMWsAZ-9ImWlsa0DfnDFZKGGLbKisnpOYPEw59S5PY1pCymzWyHsQI2lR4M',
    role: 'Admin'
  };
};

const getInitialUsers = (): UserSim[] => {
  const saved = localStorage.getItem('mael_users');
  if (saved) return JSON.parse(saved);
  return INITIAL_USERS;
};

export default function App() {
  const [user, setUser] = useState<FirebaseUser | null>(null);
  const [userProfile, setUserProfile] = useState<UserSim | null>(null);
  const [authLoading, setAuthLoading] = useState(true);
  const [activeNav, setActiveNav] = useState('dashboard');
  const [contracts, setContracts] = useState<Contract[]>(getInitialContracts);
  const [business, setBusiness] = useState(getInitialBusiness);
  const [users, setUsers] = useState<UserSim[]>(getInitialUsers);
  const [view, setView] = useState<'list' | 'config'>('list');
  
  // UI State
  const [isNotificationsOpen, setIsNotificationsOpen] = useState(false);
  const [isProfileOpen, setIsProfileOpen] = useState(false);
  
  const [config, setConfig] = useState({
    frequency: 'Weekly',
    day: 'Wed',
    duration: 6,
    requirements: ''
  });

  // Auth & Profile Listener
  useEffect(() => {
    const unsubscribeAuth = onAuthStateChanged(auth, async (user) => {
      setUser(user);
      if (!user) {
        setUserProfile(null);
        setAuthLoading(false);
      }
    });

    let unsubscribeProfile: (() => void) | undefined;

    if (user) {
      unsubscribeProfile = onSnapshot(doc(db, 'users', user.uid), (snapshot) => {
        if (snapshot.exists()) {
          const profile = snapshot.data() as UserSim;
          setUserProfile(profile);
          setBusiness(prev => ({
            ...prev,
            manager: profile.name,
            role: profile.role
          }));
        } else {
          // New user defaults to Buyer
          const newProfile: UserSim = {
            id: user.uid,
            name: user.displayName || 'Anonymous User',
            email: user.email || '',
            role: 'Buyer',
            status: 'Active'
          };
          setDoc(doc(db, 'users', user.uid), {
            ...newProfile,
            uid: user.uid,
            createdAt: Timestamp.now(),
            updatedAt: Timestamp.now()
          }).catch(err => handleFirestoreError(err, OperationType.WRITE, `users/${user.uid}`));
          // Note: The next snapshot trigger will update the state
        }
        setAuthLoading(false);
      }, (error) => {
        handleFirestoreError(error, OperationType.GET, `users/${user.uid}`);
        setAuthLoading(false);
      });
    }

    return () => {
      unsubscribeAuth();
      if (unsubscribeProfile) unsubscribeProfile();
    };
  }, [user]);

  // Real-time Contracts Listener
  useEffect(() => {
    if (!user || !userProfile) return;

    let q = query(collection(db, 'contracts'));
    
    if (userProfile.role === 'Buyer') {
      q = query(collection(db, 'contracts'), where('buyerId', '==', user.uid));
    } else if (userProfile.role === 'Supplier') {
      q = query(collection(db, 'contracts'), where('supplierId', '==', user.uid));
    }
    // Admin sees all (q remains unfiltered)

    const unsubscribe = onSnapshot(q, (snapshot) => {
      const contractData: any[] = [];
      snapshot.forEach((doc) => {
        contractData.push({ id: doc.id, ...doc.data() });
      });
      setContracts(contractData);
    }, (error) => {
      handleFirestoreError(error, OperationType.LIST, 'contracts');
    });

    return () => unsubscribe();
  }, [user, userProfile]);

  // Real-time Users Listener (Admin only)
  useEffect(() => {
    if (userProfile?.role !== 'Admin') return;

    const unsubscribe = onSnapshot(collection(db, 'users'), (snapshot) => {
      const userData: any[] = [];
      snapshot.forEach((doc) => {
        userData.push({ id: doc.id, ...doc.data() });
      });
      setUsers(userData);
    });

    return () => unsubscribe();
  }, [userProfile]);

  // Role Redirection
  useEffect(() => {
    if (business.role === 'Supplier' && (activeNav === 'market' || activeNav === 'analytics')) {
      setActiveNav('dashboard');
    }
  }, [business.role, activeNav]);

  // Filtering & Sorting State
  const [statusFilter, setStatusFilter] = useState<ContractStatus | 'All'>('All');
  const [typeFilter, setTypeFilter] = useState<SupplyType | 'All'>('All');
  const [sortBy, setSortBy] = useState<'value' | 'date'>('date');
  
  // Form State
  const [editingContract, setEditingContract] = useState<Contract | null>(null);
  const [sharingContract, setSharingContract] = useState<Contract | null>(null);
  const [isFeedbackOpen, setIsFeedbackOpen] = useState(false);
  const [feedbackText, setFeedbackText] = useState('');
  const [isSubmittingFeedback, setIsSubmittingFeedback] = useState(false);
  const [copied, setCopied] = useState(false);

  // AI State
  const [isAiOpen, setIsAiOpen] = useState(false);
  const [aiInput, setAiInput] = useState('');
  const [aiHistory, setAiHistory] = useState<{ role: 'user' | 'model', parts: { text: string }[] }[]>([]);
  const [isAiThinking, setIsAiThinking] = useState(false);
  const [aiLogisticsInsight, setAiLogisticsInsight] = useState<string | null>(null);
  const [isGeneratingAiDesc, setIsGeneratingAiDesc] = useState(false);

  // Real-time State
  const [realTimeLogistics, setRealTimeLogistics] = useState<{
    status: string;
    location: string;
    percentage: number;
    timestamp: string;
  } | null>(null);

  const [toast, setToast] = useState<{ id: string; message: string; type: 'success' | 'info' | 'warning' } | null>(null);

  useEffect(() => {
    const protocol = window.location.protocol === 'https:' ? 'wss:' : 'ws:';
    const socketUrl = `${protocol}//${window.location.host}`;
    let socket: WebSocket;

    function connect() {
      socket = new WebSocket(socketUrl);

      socket.onmessage = (event) => {
        try {
          const { type, data } = JSON.parse(event.data);
          if (type === 'INIT' || type === 'LOGISTICS_UPDATE') {
            setRealTimeLogistics(data.logisticsStatus || data);
          } else if (type === 'CONTRACT_ALERT') {
            setToast({ id: Math.random().toString(), message: data.message, type: 'info' });
            setTimeout(() => setToast(null), 5000);
          }
        } catch (e) {
          console.error('WS Error:', e);
        }
      };

      socket.onclose = () => {
        console.log('WS closed. Reconnecting...');
        setTimeout(connect, 3000);
      };
    }

    connect();
    return () => socket?.close();
  }, []);

  const handleFeedbackSubmit = async () => {
    if (!feedbackText.trim() || !user) return;
    
    setIsSubmittingFeedback(true);
    try {
      const feedbackId = doc(collection(db, 'feedback')).id;
      await setDoc(doc(db, 'feedback', feedbackId), {
        userId: user.uid,
        userName: user.displayName || 'Anonymous',
        text: feedbackText,
        createdAt: Timestamp.now()
      });
      
      setToast({ id: 'feedback-success', message: 'Thank you for your feedback!', type: 'success' });
      setFeedbackText('');
      setIsFeedbackOpen(false);
    } catch (error) {
      handleFirestoreError(error, OperationType.WRITE, 'feedback');
    } finally {
      setIsSubmittingFeedback(false);
      setTimeout(() => setToast(null), 3000);
    }
  };

  // AI Handlers
  const handleAiChat = async () => {
    if (!aiInput.trim()) return;
    const userMsg = aiInput;
    setAiInput('');
    setAiHistory(prev => [...prev, { role: 'user', parts: [{ text: userMsg }] }]);
    setIsAiThinking(true);

    const modelResponse = await aiAssistantChat(aiHistory, userMsg);
    setAiHistory(prev => [...prev, { role: 'model', parts: [{ text: modelResponse }] }]);
    setIsAiThinking(false);
  };

  const handleGenerateAiDescription = async () => {
    if (!editingContract) return;
    setIsGeneratingAiDesc(true);
    const desc = await generateContractDetails(
      editingContract.title, 
      editingContract.supplier, 
      editingContract.totalValue
    );
    setEditingContract((prev: any) => prev ? { ...prev, description: desc } : null);
    setIsGeneratingAiDesc(false);
  };

  useEffect(() => {
    if (realTimeLogistics) {
      const fetchInsight = async () => {
        const insight = await getLogisticsInsight(realTimeLogistics.status, realTimeLogistics.location);
        setAiLogisticsInsight(insight);
      };
      fetchInsight();
    }
  }, [realTimeLogistics?.status, realTimeLogistics?.location]);

  const notifications = [
    { id: 1, title: 'Delivery Incoming', body: 'Rice Supply #c1 is 2km from Arusha Hub.', time: '10m ago', type: 'info' },
    { id: 2, title: 'Payment Required', body: 'Invoice #INV-096 for Grain supply is pending.', time: '2h ago', type: 'alert' },
    { id: 3, title: 'Contract Renewal', body: 'Grain Supply agreement expires in 12 days.', time: '5h ago', type: 'warning' },
  ];
  const handleShare = (contract: Contract) => {
    setSharingContract(contract);
  };

  const handleEmailShare = () => {
    if (!sharingContract) return;
    const subject = encodeURIComponent(`Supply Contract: ${sharingContract.title}`);
    const body = encodeURIComponent(`Hi,\n\nPlease find the details for our agreement: ${sharingContract.title} with ${sharingContract.supplier}.\n\nContract Value: TSh ${sharingContract.totalValue.toLocaleString()}\nStatus: ${sharingContract.status}\n\nYou can view the full details in the Bulk Supply Portal.\n\nRegards,\n${business.manager}`);
    window.location.href = `mailto:?subject=${subject}&body=${body}`;
  };

  const copyToClipboard = () => {
    const url = window.location.href + '?contract=' + sharingContract?.id;
    navigator.clipboard.writeText(url);
    setCopied(true);
    setTimeout(() => setCopied(false), 2000);
  };

  const handlePrint = () => {
    window.print();
  };

  const filteredContracts = useMemo(() => {
    return contracts
      .filter(c => statusFilter === 'All' || c.status === statusFilter)
      .filter(c => typeFilter === 'All' || c.type === typeFilter)
      .sort((a, b) => {
        if (sortBy === 'value') return b.totalValue - a.totalValue;
        return new Date(b.startDate).getTime() - new Date(a.startDate).getTime();
      });
  }, [contracts, statusFilter, typeFilter, sortBy]);

  const activeContractsCount = contracts.filter(c => c.status === 'Active').length;

  const handleSaveContract = async (e?: React.FormEvent) => {
    if (e) e.preventDefault();
    if (!user) return;

    const contractId = editingContract?.id || doc(collection(db, 'contracts')).id;
    const newContract = {
      title: editingContract?.title || "New Bulk Contract",
      supplierId: editingContract?.supplierId || "TZA-SUP-001", // Placeholder or selected 
      supplier: editingContract?.supplier || "Pending Assignment",
      buyerId: user.uid,
      type: editingContract?.type || 'Produce',
      status: editingContract?.status || 'Pending',
      amount: editingContract?.amount || 1000,
      unit: editingContract?.unit || 'kg',
      totalValue: 1240000,
      startDate: editingContract?.startDate || new Date().toISOString().split('T')[0],
      endDate: editingContract?.endDate || new Date(Date.now() + config.duration * 30 * 24 * 60 * 60 * 1000).toISOString().split('T')[0],
      progress: editingContract?.progress || 0,
      updatedAt: Timestamp.now(),
      createdAt: editingContract ? undefined : Timestamp.now()
    };

    try {
      await setDoc(doc(db, 'contracts', contractId), newContract, { merge: true });
      setView('list');
      setEditingContract(null);
      setConfig({ frequency: 'Weekly', day: 'Wed', duration: 6, requirements: '' });
      setToast({ id: 'save-success', message: 'Contract saved successfully', type: 'success' });
    } catch (error) {
      handleFirestoreError(error, OperationType.WRITE, `contracts/${contractId}`);
    }
    setTimeout(() => setToast(null), 3000);
  };

  const [activeCategory, setActiveCategory] = useState('all');

  const getStatusColor = (status: ContractStatus) => {
    switch (status) {
      case 'Active': return 'bg-emerald-100 text-emerald-800 border-emerald-200';
      case 'Pending': return 'bg-amber-100 text-amber-800 border-amber-200';
      case 'Completed': return 'bg-blue-100 text-blue-800 border-blue-200';
      case 'Cancelled': return 'bg-rose-100 text-rose-800 border-rose-200';
    }
  };

  if (authLoading) {
    return (
      <div className="min-h-screen bg-background flex flex-col items-center justify-center">
        <motion.div 
          animate={{ scale: [1, 1.1, 1], rotate: 360 }}
          transition={{ repeat: Infinity, duration: 1.5 }}
          className="w-16 h-16 border-4 border-primary border-t-transparent rounded-full mb-6"
        />
        <p className="font-display font-medium text-outline">Initializing Secure Hub...</p>
      </div>
    );
  }

  if (!user) {
    return (
      <div className="min-h-screen bg-background flex items-center justify-center p-6 bg-[url('https://www.transparenttextures.com/patterns/cubes.png')]">
        <motion.div 
          initial={{ opacity: 0, y: 20 }}
          animate={{ opacity: 1, y: 0 }}
          className="w-full max-w-md bg-white rounded-[3rem] shadow-2xl p-12 border border-gray-100 text-center"
        >
          <div className="flex flex-col items-center leading-none mb-8">
            <span className="font-display font-black text-4xl text-primary">MAEL</span>
            <span className="font-display font-black text-xs text-outline tracking-[0.4em] mt-1">FOODS</span>
          </div>
          <h2 className="font-display font-bold text-2xl text-on-surface mb-4 tracking-tight">Secure Procurement Access</h2>
          <p className="text-on-surface-variant font-medium mb-12 italic">Sign in to manage your high-volume supply chain contracts.</p>
          <button 
            onClick={() => signInWithPopup(auth, googleProvider)}
            className="w-full h-16 bg-primary text-white rounded-2xl font-bold flex items-center justify-center gap-4 hover:scale-[1.02] active:scale-[0.98] transition-all shadow-xl shadow-primary/20"
          >
            <div className="w-6 h-6 bg-white rounded-full flex items-center justify-center overflow-hidden p-1">
              <img src="https://www.gstatic.com/firebasejs/ui/2.0.0/images/pwa/google.svg" alt="Google" />
            </div>
            Sign in with Google
          </button>
          <p className="text-[10px] font-bold text-outline uppercase tracking-widest mt-10 opacity-40">MAEL Authorized Personnel Only</p>
        </motion.div>
      </div>
    );
  }

  return (
    <div className="min-h-screen bg-background pb-32">
      {/* Header */}
      <header className="sticky top-0 z-50 bg-white/80 backdrop-blur-xl shadow-sm border-b border-gray-100 px-5 py-4 flex justify-between items-center no-print">
        <div className="flex items-center gap-4">
          <div className="w-10 h-10 rounded-full bg-primary/10 flex items-center justify-center overflow-hidden border border-primary/10">
            <img 
              className="w-full h-full object-cover cursor-pointer hover:scale-110 transition-transform" 
              src={business.avatar}
              alt="Profile"
              onClick={() => setIsProfileOpen(true)}
              referrerPolicy="no-referrer"
            />
          </div>
          <div>
            <div className="flex items-baseline gap-1">
              <h1 className="font-display font-black text-2xl text-[#FF7F00] tracking-tighter leading-none">MAEL</h1>
              <span className="font-display font-black text-sm text-[#008000] tracking-tight">FOODS</span>
            </div>
            <p className="text-[9px] font-black text-outline uppercase tracking-widest mt-0.5 opacity-70">
              {business.role === 'Supplier' ? 'Fulfillment Hub' : 'Procurement Hub'}
            </p>
          </div>
        </div>
        <div className="flex items-center gap-2">
          <button 
            onClick={() => setIsNotificationsOpen(true)}
            className="p-3 hover:bg-gray-50 rounded-2xl transition-all relative group"
          >
            <Bell className="w-6 h-6 text-outline group-hover:text-primary transition-colors" />
            <span className="absolute top-3 right-3 w-2 h-2 bg-rose-500 rounded-full border-2 border-white" />
          </button>
          <button 
            onClick={() => setIsProfileOpen(true)}
            className="hidden md:flex p-3 hover:bg-gray-50 rounded-2xl transition-all"
          >
            <Settings className="w-6 h-6 text-outline" />
          </button>
        </div>
      </header>

      <main className="max-w-[1200px] mx-auto px-5 mt-6">
        <AnimatePresence mode="wait">
          {activeNav === 'admin' ? (
            <motion.div
              key="admin"
              initial={{ opacity: 0, scale: 0.98 }}
              animate={{ opacity: 1, scale: 1 }}
              exit={{ opacity: 0, scale: 0.98 }}
              className="space-y-10"
            >
              <section className="flex justify-between items-end">
                <div>
                  <h2 className="font-display font-black text-4xl text-primary tracking-tighter">Admin Portal</h2>
                  <p className="text-on-surface-variant font-medium mt-2">Manage user identities, access levels, and system security.</p>
                </div>
                <div className="flex items-center gap-3">
                  <div className="px-5 py-3 bg-emerald-50 text-emerald-700 rounded-2xl border border-emerald-100 flex items-center gap-3">
                    <ShieldCheck className="w-5 h-5" />
                    <span className="font-bold text-sm">System Secure</span>
                  </div>
                </div>
              </section>

              {/* User Management Table */}
              <div className="bg-white rounded-[3rem] p-10 border border-gray-100 shadow-sm overflow-hidden">
                <div className="flex items-center justify-between mb-10">
                   <h3 className="font-display font-bold text-2xl flex items-center gap-3">
                     <Users className="w-7 h-7 text-primary" />
                     User Directory
                   </h3>
                   <div className="flex items-center gap-4">
                     <div className="relative">
                       <Search className="absolute left-4 top-1/2 -translate-y-1/2 w-4 h-4 text-outline" />
                       <input 
                         type="text" 
                         placeholder="Search users..." 
                         className="pl-10 pr-6 py-3 bg-gray-50 border-2 border-gray-100 rounded-2xl text-sm font-bold focus:border-primary/20 outline-none transition-all"
                       />
                     </div>
                     <button className="px-6 py-3 bg-primary text-white rounded-2xl font-bold text-sm hover:scale-[1.02] active:scale-[0.98] transition-all">
                       Invite User
                     </button>
                   </div>
                </div>

                <div className="overflow-x-auto">
                  <table className="w-full">
                    <thead>
                      <tr className="text-[10px] font-black uppercase text-outline tracking-widest border-b border-gray-100">
                        <th className="pb-6 text-left">User Identity</th>
                        <th className="pb-6 text-left">Current Role</th>
                        <th className="pb-6 text-left">Status</th>
                        <th className="pb-6 text-right">Access Controls</th>
                      </tr>
                    </thead>
                    <tbody className="divide-y divide-gray-50">
                      {users.map((user) => (
                        <tr key={user.id} className="group">
                          <td className="py-6">
                            <div className="flex items-center gap-4">
                              <div className="w-12 h-12 rounded-2xl bg-primary/10 flex items-center justify-center font-black text-primary border border-primary/5">
                                {user.name.charAt(0)}
                              </div>
                              <div>
                                <p className="font-bold text-on-surface">{user.name}</p>
                                <p className="text-xs text-outline font-medium">{user.email}</p>
                              </div>
                            </div>
                          </td>
                          <td className="py-6">
                            <div className="flex gap-1.5 overflow-x-auto pb-1">
                              {(['Admin', 'Buyer', 'Supplier'] as Role[]).map((r) => (
                                <button
                                  key={r}
                                  onClick={async () => {
                                    try {
                                      await setDoc(doc(db, 'users', user.id), { 
                                        role: r,
                                        updatedAt: Timestamp.now()
                                      }, { merge: true });
                                      setToast({ id: 'role-update', message: `Updated ${user.name} to ${r}`, type: 'success' });
                                    } catch (err) {
                                      handleFirestoreError(err, OperationType.UPDATE, `users/${user.id}`);
                                    }
                                    setTimeout(() => setToast(null), 3000);
                                  }}
                                  className={`px-3 py-1.5 rounded-xl text-[10px] font-bold transition-all border ${
                                    user.role === r 
                                      ? 'bg-primary text-white border-primary' 
                                      : 'bg-white text-outline border-gray-100 hover:border-primary/20'
                                  }`}
                                >
                                  {r}
                                </button>
                              ))}
                            </div>
                          </td>
                          <td className="py-6">
                            <span className={`px-4 py-1.5 rounded-full text-[10px] font-black uppercase ${
                              user.status === 'Active' ? 'bg-emerald-50 text-emerald-700' : 'bg-rose-50 text-rose-700'
                            }`}>
                              {user.status}
                            </span>
                          </td>
                          <td className="py-6 text-right">
                            <button className="p-3 hover:bg-gray-100 rounded-2xl text-outline hover:text-primary transition-all">
                              <MoreVertical className="w-5 h-5" />
                            </button>
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
              </div>

              {/* Security Policy Cards */}
              <div className="grid grid-cols-1 md:grid-cols-2 gap-8 pb-32">
                <div className="bg-primary text-white p-10 rounded-[3rem] relative overflow-hidden group">
                   <div className="absolute top-0 right-0 p-8 opacity-10">
                     <Monitor className="w-32 h-32" />
                   </div>
                   <h4 className="font-display font-bold text-2xl mb-4">Access Audit Logs</h4>
                   <p className="text-white/70 font-medium mb-8 leading-relaxed">View every permission change and login attempt across your logistics hub.</p>
                   <button className="px-8 py-3 bg-white text-primary rounded-2xl font-bold text-sm hover:brightness-110 transition-all">
                     View System Logs
                   </button>
                </div>
                <div className="bg-white p-10 rounded-[3rem] border border-gray-100 shadow-sm relative overflow-hidden">
                   <h4 className="font-display font-bold text-2xl mb-4 text-on-surface">Data Permissions</h4>
                   <p className="text-outline font-medium mb-8 leading-relaxed">Configure how data is shared between Suppliers as well as internal Buyers.</p>
                   <div className="space-y-4">
                     {[
                       { label: 'Allow Partial Shipments', active: true },
                       { label: 'External API Access', active: false },
                       { label: 'Role Escalation Protection', active: true }
                     ].map((policy, idx) => (
                       <div key={idx} className="flex items-center justify-between p-4 bg-gray-50 rounded-2xl border border-gray-100">
                          <span className="font-bold text-sm text-outline">{policy.label}</span>
                          <div className={`w-12 h-6 rounded-full relative p-1 cursor-pointer transition-colors ${policy.active ? 'bg-primary' : 'bg-gray-300'}`}>
                             <div className={`w-4 h-4 bg-white rounded-full transition-all ${policy.active ? 'ml-6' : 'ml-0'}`} />
                          </div>
                       </div>
                     ))}
                   </div>
                </div>
              </div>
            </motion.div>
          ) : activeNav === 'analytics' ? (
            <motion.div
              key="analytics"
              initial={{ opacity: 0, scale: 0.98 }}
              animate={{ opacity: 1, scale: 1 }}
              exit={{ opacity: 0, scale: 0.98 }}
              className="space-y-10"
            >
              {/* Stats Header */}
              <section>
                <h2 className="font-display font-black text-4xl text-primary tracking-tighter">Business Analytics</h2>
                <p className="text-on-surface-variant font-medium mt-2">Deep dive into your procurement performance and spend efficiency.</p>
              </section>

              {/* Data Summary Grid */}
              <div className="grid grid-cols-1 md:grid-cols-4 gap-6">
                {[
                  { label: 'Total Volume', value: `${contracts.reduce((acc, c) => acc + c.amount, 0).toLocaleString()}kg`, icon: <Package />, color: 'bg-emerald-50 text-emerald-700' },
                  { label: 'Asset Value', value: `TSh ${(contracts.reduce((acc, c) => acc + c.totalValue, 0) / 1000000).toFixed(1)}M`, icon: <Zap />, color: 'bg-amber-50 text-amber-700' },
                  { label: 'Avg Duration', value: `${Math.round(contracts.length > 0 ? 6 : 0)} Months`, icon: <Calendar />, color: 'bg-rose-50 text-rose-700' },
                  { label: 'Active Contracts', value: activeContractsCount, icon: <CheckCircle2 />, color: 'bg-blue-50 text-blue-700' },
                ].map((stat, idx) => (
                  <div key={idx} className="bg-white p-6 rounded-[2rem] border border-gray-100 shadow-sm flex items-center gap-5">
                    <div className={`p-4 rounded-2xl ${stat.color}`}>{stat.icon}</div>
                    <div>
                      <p className="text-[10px] font-black uppercase text-outline tracking-widest">{stat.label}</p>
                      <p className="text-xl font-black text-on-surface">{stat.value}</p>
                    </div>
                  </div>
                ))}
              </div>

              <div className="grid grid-cols-1 lg:grid-cols-12 gap-8">
                {/* Spend Distribution (Bar) */}
                <div className="lg:col-span-8 bg-white p-8 rounded-[3rem] border border-gray-100 shadow-sm">
                  <h3 className="font-display font-bold text-2xl mb-8 flex items-center gap-2">
                    <TrendingUp className="w-6 h-6 text-emerald-600" />
                    Supplier Spend Analysis
                  </h3>
                  <div className="h-[350px] w-full">
                    <ResponsiveContainer width="100%" height="100%">
                      <BarChart data={contracts.map(c => ({ name: c.supplier.split(' ')[0], value: c.totalValue }))}>
                        <CartesianGrid strokeDasharray="3 3" vertical={false} stroke="#f0f0f0" />
                        <XAxis 
                          dataKey="name" 
                          axisLine={false} 
                          tickLine={false} 
                          tick={{ fill: '#707973', fontSize: 10, fontWeight: 700 }}
                          dy={10}
                        />
                        <YAxis 
                          axisLine={false} 
                          tickLine={false} 
                          tick={{ fill: '#707973', fontSize: 10, fontWeight: 700 }}
                          tickFormatter={(val) => `TSh ${val / 1000}k`}
                        />
                        <Tooltip 
                          contentStyle={{ borderRadius: '16px', border: 'none', boxShadow: '0 10px 30px rgba(0,0,0,0.1)', fontWeight: 'bold' }}
                        />
                        <Bar dataKey="value" fill="#0f5238" radius={[8, 8, 0, 0]} barSize={40} />
                      </BarChart>
                    </ResponsiveContainer>
                  </div>
                </div>

                {/* Supply Mix (Pie) */}
                <div className="lg:col-span-4 bg-white p-8 rounded-[3rem] border border-gray-100 shadow-sm flex flex-col">
                  <h3 className="font-display font-bold text-2xl mb-8 flex items-center gap-2">
                     <PieChartIcon className="w-6 h-6 text-amber-600" />
                     Supply Type Mix
                  </h3>
                  <div className="h-[250px] w-full flex-1">
                    <ResponsiveContainer width="100%" height="100%">
                      <PieChart>
                        <Pie
                          data={[
                            { name: 'Grains', value: contracts.filter(c => c.type === 'Grains').length },
                            { name: 'Produce', value: contracts.filter(c => c.type === 'Produce').length },
                            { name: 'Protein', value: contracts.filter(c => c.type === 'Protein').length },
                          ].filter(d => d.value > 0)}
                          cx="50%"
                          cy="50%"
                          innerRadius={60}
                          outerRadius={80}
                          paddingAngle={8}
                          dataKey="value"
                        >
                          {[ '#0f5238', '#fbbf24', '#842700' ].map((color, index) => (
                            <Cell key={`cell-${index}`} fill={color} stroke="none" />
                          ))}
                        </Pie>
                        <Tooltip />
                      </PieChart>
                    </ResponsiveContainer>
                  </div>
                  <div className="space-y-3 mt-4">
                    {[
                      { label: 'Grains', color: 'bg-[#0f5238]' },
                      { label: 'Produce', color: 'bg-[#fbbf24]' },
                      { label: 'Protein', color: 'bg-[#842700]' }
                    ].map((item, idx) => (
                      <div key={idx} className="flex items-center justify-between">
                         <div className="flex items-center gap-2">
                            <div className={`w-3 h-3 rounded-full ${item.color}`} />
                            <span className="text-sm font-bold text-outline">{item.label}</span>
                         </div>
                         <span className="text-sm font-black">{contracts.filter(c => c.type === item.label).length}</span>
                      </div>
                    ))}
                  </div>
                </div>
              </div>

              {/* Performance Heatmap Table Placeholder */}
              <div className="bg-white rounded-[3rem] p-10 border border-gray-100 shadow-sm">
                <div className="flex justify-between items-center mb-8">
                   <h3 className="font-display font-bold text-2xl">Supplier Reliability Index</h3>
                   <button className="text-primary font-bold text-sm flex items-center gap-2 hover:opacity-70 transition-opacity">
                     Export Detailed PDF <Download className="w-4 h-4" />
                   </button>
                </div>
                <div className="space-y-6">
                  {contracts.map((c, i) => (
                    <div key={i} className="flex items-center justify-between p-4 bg-gray-50 rounded-2xl hover:bg-primary/5 transition-colors group">
                      <div className="flex items-center gap-4">
                         <div className="w-12 h-12 bg-white rounded-xl flex items-center justify-center font-black text-primary border border-gray-100 shadow-sm">
                           {c.supplier.charAt(0)}
                         </div>
                         <div>
                            <p className="font-bold text-on-surface">{c.supplier}</p>
                            <p className="text-[10px] font-black uppercase text-outline tracking-widest">{c.title}</p>
                         </div>
                      </div>
                      <div className="flex items-center gap-12">
                         <div className="hidden md:block">
                            <p className="text-[10px] font-black uppercase text-outline mb-1 text-right">Delivery Health</p>
                            <div className="flex gap-1">
                               {[1,2,3,4,5].map(dot => (
                                 <div key={dot} className={`w-3 h-1.5 rounded-full ${dot <= (c.progress / 20) ? 'bg-emerald-500' : 'bg-gray-200'}`} />
                               ))}
                            </div>
                         </div>
                         <div className="text-right min-w-[80px]">
                           <p className="text-[10px] font-black uppercase text-outline mb-0.5">Reliability</p>
                           <p className="font-black text-emerald-600">{Math.min(100, c.progress + 15)}%</p>
                         </div>
                      </div>
                    </div>
                  ))}
                </div>
              </div>
            </motion.div>
          ) : activeNav === 'dashboard' ? (
            <motion.div
              key="dashboard"
              initial={{ opacity: 0, y: 10 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: -10 }}
              className="space-y-10"
            >
              {/* Dashboard Header */}
              <section className="flex flex-col md:flex-row md:items-end justify-between gap-6">
                <div>
                  <span className="text-primary font-bold text-[10px] uppercase tracking-[0.2em]">
                    {business.role === 'Supplier' ? 'Usimamizi wa Ugavi' : 'Mikataba Yangu'}
                  </span>
                  <h2 className="font-display font-bold text-4xl text-on-background mt-1 tracking-tight">
                    {business.role === 'Supplier' ? 'Fulfillment Dashboard' : 'Active Business Dashboard'}
                  </h2>
                  <p className="text-on-surface-variant font-medium mt-2 text-lg">
                    {business.role === 'Supplier' 
                      ? 'Track your active deliveries and fulfillment commitments.' 
                      : 'Overview of your ongoing supply agreements and procurement cycles.'}
                  </p>
                </div>
                {(business.role === 'Admin' || business.role === 'Buyer') && (
                  <button 
                    onClick={() => { setEditingContract(null); setView('config'); setActiveNav('contracts'); }}
                    className="bg-secondary text-white px-8 py-4 rounded-2xl font-bold hover:brightness-110 active:scale-95 transition-all flex items-center gap-2 shadow-xl shadow-secondary/20"
                  >
                    <Plus className="w-5 h-5" />
                    New Agreement
                  </button>
                )}
              </section>

              {/* Bento Grid */}
              <div className="grid grid-cols-1 lg:grid-cols-12 gap-6">
                {/* Left Column: Ongoing Agreements & Payments */}
                <div className="lg:col-span-8 space-y-6">
                  {/* Ongoing Agreements List */}
                  <div className="bg-white rounded-3xl shadow-sm border border-gray-100 overflow-hidden">
                    <div className="p-6 border-b border-gray-50 flex justify-between items-center">
                      <h3 className="font-display font-bold text-2xl text-primary">
                        {business.role === 'Supplier' ? 'Active Fulfillment Deliveries' : 'Ongoing Agreements'}
                      </h3>
                      <span className="text-[10px] font-black uppercase text-outline tracking-widest">{activeContractsCount} Contracts Active</span>
                    </div>
                    <div className="divide-y divide-gray-50">
                      {contracts.slice(0, 3).map((contract) => (
                        <div key={contract.id} className="p-6 hover:bg-gray-50 transition-colors flex flex-col sm:flex-row sm:items-center justify-between gap-6">
                          <div className="flex gap-4 items-start">
                            <div className={`p-3 rounded-2xl ${
                              contract.type === 'Grains' ? 'bg-amber-100 text-amber-700' :
                              contract.type === 'Produce' ? 'bg-emerald-100 text-emerald-700' :
                              'bg-primary-fixed text-primary'
                            }`}>
                              {contract.type === 'Grains' ? <Wheat className="w-6 h-6" /> :
                               contract.type === 'Produce' ? <Leaf className="w-6 h-6" /> :
                               <Package className="w-6 h-6" />}
                            </div>
                            <div>
                              <h4 className="font-bold text-lg text-on-surface leading-tight">{contract.title}</h4>
                              <div className="flex flex-wrap gap-x-4 gap-y-1 mt-1 text-[11px] font-bold text-outline uppercase tracking-wider">
                                <span className="flex items-center gap-1"><Calendar className="w-3 h-3" /> Next: {contract.endDate}</span>
                                <span className="flex items-center gap-1"><Zap className="w-3 h-3" /> Spend: TSh {(contract.totalValue / 1000000).toFixed(1)}M</span>
                              </div>
                            </div>
                          </div>
                          <div className="flex items-center gap-3">
                            <span className={`px-3 py-1 rounded-full text-[10px] font-bold uppercase border ${getStatusColor(contract.status)}`}>
                              {contract.status}
                            </span>
                            <button 
                              onClick={() => setSharingContract(contract)}
                              className="p-2 border-2 border-gray-100 text-outline hover:text-primary hover:border-primary/20 rounded-xl transition-all"
                              title="Share Contract"
                            >
                              <Share2 className="w-4 h-4" />
                            </button>
                            <button 
                              onClick={() => {
                                if (business.role === 'Supplier') {
                                  // Suppliers could have a different action, but for now we reuse manage with a different label or filter
                                  setEditingContract(contract); setView('config'); setActiveNav('contracts');
                                } else {
                                  setEditingContract(contract); setView('config'); setActiveNav('contracts');
                                }
                              }}
                              className="border-2 border-primary text-primary px-5 py-2 rounded-xl font-bold text-sm hover:bg-primary hover:text-white transition-all shadow-sm"
                            >
                              {business.role === 'Supplier' ? 'Update Status' : 'Manage'}
                            </button>
                          </div>
                        </div>
                      ))}
                    </div>
                  </div>

                  {/* Payment History Table */}
                  <div className="bg-white rounded-3xl shadow-sm border border-gray-100 p-6">
                    <h3 className="font-display font-bold text-2xl text-on-surface mb-6">Payment History</h3>
                    <div className="overflow-x-auto">
                      <table className="w-full text-left">
                        <thead>
                          <tr className="text-[10px] font-black uppercase text-outline border-b border-gray-50 tracking-widest pb-3">
                            <th className="pb-4">Invoice ID</th>
                            <th className="pb-4">Date</th>
                            <th className="pb-4 text-right">Amount</th>
                            <th className="pb-4 text-center">Status</th>
                            <th className="pb-4"></th>
                          </tr>
                        </thead>
                        <tbody className="divide-y divide-gray-50">
                          {PAYMENTS.map((payment) => (
                            <tr key={payment.id} className="text-sm">
                              <td className="py-4 font-mono font-bold text-primary">{payment.id}</td>
                              <td className="py-4 text-outline font-medium">{payment.date}</td>
                              <td className="py-4 text-right font-black">TSh {payment.amount.toLocaleString()}</td>
                              <td className="py-4 text-center">
                                <span className={`px-3 py-0.5 rounded-full text-[10px] font-bold uppercase ${
                                  payment.status === 'Paid' ? 'bg-emerald-100 text-emerald-800' : 'bg-amber-100 text-amber-800'
                                }`}>
                                  {payment.status}
                                </span>
                              </td>
                              <td className="py-4 text-right">
                                <button className="text-primary hover:scale-110 transition-transform">
                                  {payment.status === 'Paid' ? <Download className="w-5 h-5" /> : <Receipt className="w-5 h-5" />}
                                </button>
                              </td>
                            </tr>
                          ))}
                        </tbody>
                      </table>
                    </div>
                  </div>
                </div>

                {/* Right Column: Logistics & Summary */}
                <div className="lg:col-span-4 space-y-6">
                  {/* Logistics Status Timeline */}
                  <div className="bg-primary text-white rounded-3xl shadow-2xl p-8 relative overflow-hidden group">
                    <div className="absolute -right-8 -top-8 opacity-10 transform rotate-12 group-hover:rotate-6 transition-transform duration-500">
                      <Truck className="w-32 h-32" />
                    </div>
                    <div className="relative z-10">
                      <h3 className="font-display font-bold text-2xl mb-2 flex items-center gap-2">
                        <Truck className="w-6 h-6" />
                        Logistics Status
                      </h3>
                      <p className="text-white/70 text-sm font-medium mb-8 italic">
                        {realTimeLogistics ? `Updated at ${realTimeLogistics.timestamp}` : 'Real-time update for bulk grain shipment #TZA-9921'}
                      </p>
                      
                      <div className="space-y-8">
                        <div className="flex items-center gap-4">
                          <div className="flex flex-col items-center">
                            <div className="w-3 h-3 bg-white rounded-full ring-4 ring-white/20"></div>
                            <div className="w-0.5 h-12 bg-white/20 mt-1"></div>
                          </div>
                          <div className="flex-1 pb-1">
                            <p className="font-bold text-sm leading-none opacity-60">Arrived at Depot</p>
                            <p className="text-[10px] font-bold text-white/50 uppercase mt-1 tracking-widest">Dar Es Salaam • 08:30 AM</p>
                          </div>
                        </div>

                        <div className="flex items-center gap-4">
                          <div className="flex flex-col items-center">
                            <motion.div 
                              animate={{ scale: [1, 1.2, 1] }}
                              transition={{ repeat: Infinity, duration: 2 }}
                              className="w-4 h-4 bg-tertiary rounded-full ring-4 ring-white/30 border-2 border-primary"
                            />
                            <div className="w-0.5 h-12 bg-white/20 mt-1"></div>
                          </div>
                          <div className="flex-1 pb-1">
                            <p className="font-bold text-base leading-none text-white">
                              {realTimeLogistics?.status || 'In Transit'}
                            </p>
                            <p className="text-[10px] font-bold text-tertiary uppercase mt-1 tracking-widest">
                              {realTimeLogistics?.location || 'En route to Arusha Hub'}
                            </p>
                          </div>
                        </div>

                        <div className="flex items-center gap-4 opacity-40">
                          <div className="w-3 h-3 border-2 border-white rounded-full ml-0.5"></div>
                          <div className="flex-1">
                            <p className="font-bold text-sm leading-none">
                              {realTimeLogistics?.status === 'Delivered' ? 'Completed' : 'Delivered'}
                            </p>
                            <p className="text-[10px] font-bold uppercase mt-1 tracking-widest">Expected Wednesday</p>
                          </div>
                        </div>
                      </div>

                      {/* AI Logistics Insight */}
                      <AnimatePresence>
                        {aiLogisticsInsight && (
                          <motion.div 
                            initial={{ opacity: 0, scale: 0.95 }}
                            animate={{ opacity: 1, scale: 1 }}
                            className="mt-6 p-4 bg-white/10 rounded-2xl border border-white/10 backdrop-blur-sm"
                          >
                            <div className="flex gap-3">
                              <div className="p-1.5 bg-tertiary/20 rounded-lg h-fit">
                                <Sparkles className="w-3.5 h-3.5 text-tertiary" />
                              </div>
                              <div>
                                <p className="text-[9px] font-black uppercase tracking-widest text-white/50 mb-1">AI Logistics Pulse</p>
                                <p className="text-sm font-medium text-white italic leading-snug">"{aiLogisticsInsight}"</p>
                              </div>
                            </div>
                          </motion.div>
                        )}
                      </AnimatePresence>
                      
                      <button 
                        onClick={() => setIsNotificationsOpen(true)}
                        className="w-full mt-10 bg-white text-primary font-bold py-4 rounded-2xl hover:brightness-110 active:scale-95 transition-all shadow-lg"
                      >
                        Track Full Shipment
                      </button>
                    </div>
                  </div>

                  {/* Monthly Spend Summary */}
                  <div className="bg-white rounded-3xl shadow-sm border border-gray-100 p-8">
                    <h3 className="text-[10px] font-black uppercase text-outline mb-4 tracking-[0.2em]">Cumulative Monthly Spend</h3>
                    <div className="flex items-baseline gap-2 mb-8">
                      <span className="text-4xl font-black text-primary tracking-tighter">TSh 18.5M</span>
                      <span className="text-emerald-600 font-bold text-xs flex items-center gap-0.5">
                        <TrendingUp className="w-4 h-4" />
                        12%
                      </span>
                    </div>
                    
                    <div className="space-y-4">
                      <div className="flex justify-between text-[10px] font-black uppercase text-outline tracking-widest">
                        <span>Produce Budget</span>
                        <span className="text-on-surface">TSh 5M / 8M</span>
                      </div>
                      <div className="w-full bg-gray-100 rounded-full h-3 overflow-hidden">
                        <motion.div 
                          initial={{ width: 0 }}
                          whileInView={{ width: '62.5%' }}
                          className="bg-primary h-full rounded-full"
                        />
                      </div>
                    </div>
                  </div>

                  {/* Harvest Visual */}
                  <div className="rounded-3xl overflow-hidden aspect-[4/3] relative group cursor-pointer shadow-sm border border-gray-100">
                    <img 
                      src="https://lh3.googleusercontent.com/aida-public/AB6AXuDr-S_VPLuqv2i-4HJ8sulAkOn1v4XqZWde2hRyJjF9o32otdefRD3Vj8bblS4OUWQBOnW8vaoWAZjE9b1ps5q7jj-55NuCJKk3AdSRh5MmPzT9F_Q_dAAaXDvM5ADB4FRkuGB2T10IIVGUCLnZc11UEFtRwdDdepbhrvi42qZtdnkKNSurDmwMvc4sXsPkQyjiNm0K6Ohh0-EiznB5O5HJHx9966IBeiTyB3kC8rceBjxkYLnrLSK8Aga6jszKupqDqNDU9srDwkg" 
                      className="w-full h-full object-cover group-hover:scale-110 transition-transform duration-1000"
                      alt="Farm-to-Hub"
                    />
                    <div className="absolute inset-0 bg-gradient-to-t from-primary/90 via-transparent to-transparent flex flex-col justify-end p-8">
                      <div className="flex items-center gap-2 mb-1">
                        <Monitor className="w-5 h-5 text-white/80" />
                        <span className="text-white text-lg font-bold leading-tight tracking-tight underline decoration-white/20 underline-offset-4">Harvest to Hub Monitoring</span>
                      </div>
                      <p className="text-white/80 text-[10px] font-bold uppercase tracking-widest">Live footage from our Grains Facility</p>
                    </div>
                  </div>
                </div>
              </div>
            </motion.div>
          ) : activeNav === 'market' ? (
            <motion.div 
              key="market"
              initial={{ opacity: 0, x: -10 }}
              animate={{ opacity: 1, x: 0 }}
              exit={{ opacity: 0, x: 10 }}
              className="space-y-8"
            >
              {/* Market Search */}
              <section>
                <div className="relative group">
                  <div className="absolute inset-y-0 left-4 flex items-center pointer-events-none">
                    <Search className="w-5 h-5 text-outline" />
                  </div>
                  <input 
                    type="text" 
                    placeholder="Search bulk inventory..."
                    className="w-full pl-12 pr-4 py-4 bg-white border-none rounded-2xl shadow-sm focus:ring-2 focus:ring-primary/20 text-body-md transition-all outline-none"
                  />
                </div>
              </section>

              {/* Market Categories */}
              <section className="overflow-x-auto no-scrollbar">
                <div className="flex gap-3 pb-2">
                  {CATEGORIES.map((cat) => (
                    <button
                      key={cat.id}
                      onClick={() => setActiveCategory(cat.id)}
                      className={`flex items-center gap-2 px-6 py-2.5 rounded-full font-sans text-sm font-semibold whitespace-nowrap transition-all ${
                        activeCategory === cat.id 
                          ? 'bg-primary text-white shadow-md' 
                          : 'bg-surface-container-high text-on-surface-variant hover:bg-surface-container-highest'
                      }`}
                    >
                      {cat.icon}
                      {cat.label}
                    </button>
                  ))}
                </div>
              </section>

              {/* Market Products */}
              <section className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-6">
                {PRODUCTS.map((product) => (
                  <div key={product.id} className="bg-white rounded-2xl overflow-hidden shadow-sm hover:shadow-xl transition-all flex flex-col group border border-gray-100">
                    <div className="relative h-64 overflow-hidden">
                      <img src={product.image} className="w-full h-full object-cover group-hover:scale-105 transition-transform duration-700" alt={product.name} referrerPolicy="no-referrer" />
                      <div className="absolute top-4 right-4 bg-primary-container text-on-primary-container px-3 py-1 rounded-full text-[11px] font-bold uppercase tracking-wider">{product.badge}</div>
                    </div>
                    <div className="p-6 space-y-4">
                      <h3 className="font-display font-semibold text-xl">{product.name}</h3>
                      <div className="flex items-center gap-2 text-primary/80 font-semibold uppercase text-xs">
                        {product.icon} {product.location}
                      </div>
                      <div className="bg-surface-container-low p-4 rounded-xl">
                        <div className="flex justify-between items-end">
                          <div>
                            <p className="text-[10px] text-outline font-bold uppercase mb-1">Bulk Pricing</p>
                            <p className="text-xl font-bold text-primary">TSh {product.price}</p>
                          </div>
                          <div className="text-right">
                            <p className="text-xs text-tertiary font-bold">Save {product.discount}</p>
                          </div>
                        </div>
                      </div>
                      <div className="flex flex-col gap-3">
                        <button className="w-full bg-secondary-container text-on-secondary-container py-3 rounded-xl font-bold hover:brightness-105 active:scale-[0.98] transition-all">
                          Quick Purchase
                        </button>
                        <button 
                          onClick={() => { setEditingContract(null); setView('config'); }}
                          className="w-full border-2 border-primary text-primary py-3 rounded-xl font-bold hover:bg-primary/5 transition-colors"
                        >
                          Setup Recurring Contract
                        </button>
                      </div>
                    </div>
                  </div>
                ))}
              </section>
            </motion.div>
          ) : view === 'list' ? (
            <motion.div 
              key="contracts"
              initial={{ opacity: 0 }}
              animate={{ opacity: 1 }}
              exit={{ opacity: 0 }}
              className="space-y-6"
            >
              {/* Contracts Header */}
              <div className="flex flex-col md:flex-row md:items-center justify-between gap-4">
                <div>
                  <h2 className="font-display font-bold text-3xl text-primary">Bulk Contracts</h2>
                  <p className="text-on-surface-variant mt-1 font-medium">Manage and track your active supply agreements.</p>
                </div>
                <button 
                  onClick={() => { setEditingContract(null); setView('config'); }}
                  className="flex items-center justify-center gap-2 bg-primary text-white px-6 py-4 rounded-2xl font-bold shadow-xl shadow-primary/20 hover:scale-[1.02] active:scale-[0.98] transition-all"
                >
                  <Plus className="w-5 h-5" />
                  New Contract
                </button>
              </div>

              {/* Filters & Sorting */}
              <section className="bg-white p-4 rounded-3xl shadow-sm border border-gray-100 flex flex-wrap items-center gap-4">
                <div className="flex items-center gap-2 px-3 py-1.5 bg-gray-50 rounded-xl">
                  <Filter className="w-4 h-4 text-outline" />
                  <select 
                    className="bg-transparent text-sm font-semibold outline-none cursor-pointer"
                    value={statusFilter}
                    onChange={(e) => setStatusFilter(e.target.value as any)}
                  >
                    <option value="All">All Status</option>
                    <option value="Active">Active</option>
                    <option value="Pending">Pending</option>
                    <option value="Completed">Completed</option>
                  </select>
                </div>

                <div className="flex items-center gap-2 px-3 py-1.5 bg-gray-50 rounded-xl">
                  <Layers className="w-4 h-4 text-outline" />
                  <select 
                    className="bg-transparent text-sm font-semibold outline-none cursor-pointer"
                    value={typeFilter}
                    onChange={(e) => setTypeFilter(e.target.value as any)}
                  >
                    <option value="All">All Types</option>
                    <option value="Grains">Grains</option>
                    <option value="Produce">Produce</option>
                    <option value="Protein">Protein</option>
                  </select>
                </div>

                <div className="flex items-center gap-2 px-3 py-1.5 bg-gray-50 rounded-xl ml-auto">
                  <ArrowUpDown className="w-4 h-4 text-outline" />
                  <select 
                    className="bg-transparent text-sm font-semibold outline-none cursor-pointer"
                    value={sortBy}
                    onChange={(e) => setSortBy(e.target.value as any)}
                  >
                    <option value="date">Sort by Date</option>
                    <option value="value">Sort by Value</option>
                  </select>
                </div>
              </section>

              {/* Contract List */}
              <div className="space-y-4">
                <AnimatePresence mode="popLayout">
                  {filteredContracts.map((contract) => (
                    <motion.div
                      key={contract.id}
                      layout
                      initial={{ opacity: 0, scale: 0.95 }}
                      animate={{ opacity: 1, scale: 1 }}
                      exit={{ opacity: 0, scale: 0.95 }}
                      className="bg-white rounded-3xl p-6 shadow-sm border border-gray-100 group hover:shadow-md transition-all"
                    >
                      <div className="flex flex-col md:flex-row gap-6">
                        <div className="flex-1 space-y-4">
                          <div className="flex items-start justify-between">
                            <div>
                              <div className="flex items-center gap-2 mb-1">
                                <span className={`px-3 py-0.5 rounded-full text-[10px] font-bold uppercase tracking-widest border ${getStatusColor(contract.status)}`}>
                                  {contract.status}
                                </span>
                                <span className="text-[10px] font-bold text-outline uppercase tracking-widest bg-gray-100 px-3 py-0.5 rounded-full">
                                  {contract.type}
                                </span>
                              </div>
                              <h3 className="font-display font-bold text-2xl text-on-surface group-hover:text-primary transition-colors">
                                {contract.title}
                              </h3>
                              <p className="text-on-surface-variant text-sm font-medium flex items-center gap-1.5 mt-1">
                                <Store className="w-4 h-4 text-outline" /> {contract.supplier}
                              </p>
                            </div>
                            <button 
                              onClick={() => { setEditingContract(contract); setView('config'); }}
                              className="p-2 hover:bg-primary/5 rounded-full transition-colors text-primary"
                            >
                              <Edit2 className="w-5 h-5" />
                            </button>
                          </div>

                          <div className="grid grid-cols-2 md:grid-cols-4 gap-4">
                            <div className="space-y-1">
                              <p className="text-[10px] font-bold text-outline uppercase tracking-widest">Total Value</p>
                              <p className="font-display font-bold text-lg">TSh {contract.totalValue.toLocaleString()}</p>
                            </div>
                            <div className="space-y-1">
                              <p className="text-[10px] font-bold text-outline uppercase tracking-widest">Volume</p>
                              <p className="font-display font-bold text-lg">{contract.amount.toLocaleString()} {contract.unit}</p>
                            </div>
                            <div className="space-y-1">
                              <p className="text-[10px] font-bold text-outline uppercase tracking-widest">Starts</p>
                              <p className="font-sans font-semibold text-sm flex items-center gap-1.5">
                                <Calendar className="w-4 h-4 text-outline" /> {contract.startDate}
                              </p>
                            </div>
                            <div className="space-y-1">
                              <p className="text-[10px] font-bold text-outline uppercase tracking-widest">Ends</p>
                              <p className="font-sans font-semibold text-sm flex items-center gap-1.5">
                                <Calendar className="w-4 h-4 text-outline" /> {contract.endDate}
                              </p>
                            </div>
                          </div>

                          <div className="space-y-2 pt-2">
                            <div className="flex justify-between text-[11px] font-bold text-outline uppercase tracking-widest">
                              <span>Delivery Progress</span>
                              <span className="text-primary">{contract.progress}%</span>
                            </div>
                            <div className="h-2 w-full bg-gray-100 rounded-full overflow-hidden">
                              <motion.div 
                                initial={{ width: 0 }}
                                animate={{ width: `${contract.progress}%` }}
                                className="h-full bg-primary"
                              />
                            </div>
                          </div>
                        </div>

                        <div className="md:w-px bg-gray-100" />

                        <div className="md:w-32 flex flex-col justify-center items-center gap-4">
                          <button 
                            onClick={() => handleShare(contract)}
                            className="w-full py-3 bg-white border border-gray-200 hover:border-primary/20 hover:bg-primary/5 text-primary text-sm font-bold rounded-2xl transition-all flex items-center justify-center gap-2"
                          >
                            <Share2 className="w-4 h-4" /> Share
                          </button>
                          <button className="w-full py-3 bg-gray-50 hover:bg-primary/5 text-primary text-sm font-bold rounded-2xl transition-all flex items-center justify-center gap-2">
                            Docs <ArrowRight className="w-4 h-4" />
                          </button>
                        </div>
                      </div>
                    </motion.div>
                  ))}
                  {filteredContracts.length === 0 && (
                    <motion.div 
                      initial={{ opacity: 0 }}
                      animate={{ opacity: 1 }}
                      className="text-center py-20 bg-gray-50 rounded-3xl border-2 border-dashed border-gray-200"
                    >
                      <div className="bg-white w-16 h-16 rounded-full flex items-center justify-center mx-auto mb-4 shadow-sm">
                        <ClipboardList className="w-8 h-8 text-outline opacity-30" />
                      </div>
                      <h3 className="font-display font-bold text-xl text-outline">No contracts found</h3>
                      <p className="text-outline opacity-70 mt-2">Try adjusting your filters or create a new one.</p>
                    </motion.div>
                  )}
                </AnimatePresence>
              </div>
            </motion.div>
          ) : (
            <motion.div
              key="config"
              initial={{ opacity: 0, y: 20 }}
              animate={{ opacity: 1, y: 0 }}
              exit={{ opacity: 0, y: 20 }}
              className="space-y-10"
            >
              {/* Context */}
              <section className="flex flex-col md:flex-row md:items-end justify-between gap-6">
                <div className="max-w-2xl">
                  <button 
                    onClick={() => setView('list')}
                    className="flex items-center gap-2 text-primary font-bold text-sm mb-4 hover:opacity-70 transition-opacity"
                  >
                    <X className="w-4 h-4" /> Back to Contracts
                  </button>
                  <h2 className="font-display font-bold text-4xl text-primary tracking-tight">Contract Configuration</h2>
                  <p className="text-on-surface-variant mt-2 text-lg font-medium leading-relaxed">
                    Set up your recurring fresh supply chain. Define your frequency, duration, and specific requirements for seamless delivery.
                  </p>
                </div>
                {editingContract && (
                  <button 
                    onClick={() => setSharingContract(editingContract)}
                    className="bg-white text-primary border-2 border-primary/20 px-8 py-4 rounded-2xl font-bold hover:bg-primary/5 active:scale-95 transition-all flex items-center gap-2"
                  >
                    <Share2 className="w-5 h-5" />
                    Share Agreement
                  </button>
                )}
              </section>

              <div className="grid grid-cols-1 lg:grid-cols-12 gap-8 items-start">
                <div className="lg:col-span-8 space-y-8">
                  {/* Schedule */}
                  <div className="bg-white p-8 rounded-3xl shadow-sm border border-gray-100 space-y-8">
                    <div className="flex items-center gap-3">
                      <div className="p-2 bg-primary/10 rounded-xl text-primary">
                        <Calendar className="w-6 h-6" />
                      </div>
                      <h3 className="font-display font-bold text-2xl">Ratiba ya Uwasilishaji (Delivery Schedule)</h3>
                    </div>

                    <div className="space-y-4">
                      <label className="text-[10px] font-black uppercase tracking-widest text-outline">Frequency</label>
                      <div className="grid grid-cols-3 gap-3">
                        {['Weekly', 'Bi-Weekly', 'Monthly'].map((f) => (
                          <button
                            key={f}
                            onClick={() => setConfig(prev => ({ ...prev, frequency: f }))}
                            className={`py-4 px-6 rounded-2xl font-bold text-sm transition-all border-2 ${
                              config.frequency === f 
                                ? 'bg-primary border-primary text-primary bg-primary/5 shadow-sm' 
                                : 'bg-white border-gray-100 text-outline hover:border-gray-200'
                            }`}
                          >
                            {f}
                          </button>
                        ))}
                      </div>
                    </div>

                    <div className="space-y-4">
                      <label className="text-[10px] font-black uppercase tracking-widest text-outline">Preferred Delivery Day</label>
                      <div className="flex flex-wrap gap-3">
                        {['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'].map((d) => (
                          <button
                            key={d}
                            onClick={() => setConfig(prev => ({ ...prev, day: d }))}
                            className={`w-14 h-14 flex items-center justify-center rounded-2xl font-bold transition-all border-2 ${
                              config.day === d 
                                ? 'bg-primary border-primary text-white shadow-lg' 
                                : 'bg-white border-gray-100 text-outline hover:border-gray-200'
                            }`}
                          >
                            {d}
                          </button>
                        ))}
                      </div>
                    </div>

                    <div className="space-y-4 pt-4">
                      <div className="flex justify-between items-center">
                        <label className="text-[10px] font-black uppercase tracking-widest text-outline">Contract Duration</label>
                        <span className="text-primary font-black text-lg">{config.duration} Months</span>
                      </div>
                      <input 
                        type="range" 
                        min="3" 
                        max="12" 
                        step="3"
                        value={config.duration}
                        onChange={(e) => setConfig(prev => ({ ...prev, duration: parseInt(e.target.value) }))}
                        className="w-full h-2 bg-gray-100 rounded-lg appearance-none cursor-pointer accent-primary"
                      />
                      <div className="flex justify-between font-bold text-[10px] text-outline opacity-50 uppercase tracking-widest">
                        <span>3 MO</span>
                        <span>6 MO</span>
                        <span>9 MO</span>
                        <span>12 MO</span>
                      </div>
                    </div>
                  </div>

                  {/* Requirements */}
                  <div className="bg-white p-8 rounded-3xl shadow-sm border border-gray-100 space-y-6">
                    <div className="flex items-center gap-3">
                      <div className="p-2 bg-secondary/10 rounded-xl text-secondary">
                        <Edit2 className="w-6 h-6" />
                      </div>
                      <div className="flex items-center justify-between">
                      <h3 className="font-display font-bold text-2xl">Custom Requirements</h3>
                      <button 
                        onClick={handleGenerateAiDescription}
                        disabled={isGeneratingAiDesc}
                        className="flex items-center gap-1.5 text-primary text-[10px] font-black uppercase tracking-widest hover:brightness-75 transition-all disabled:opacity-50"
                      >
                        {isGeneratingAiDesc ? (
                          <motion.div animate={{ rotate: 360 }} transition={{ repeat: Infinity, duration: 1 }} className="w-3 h-3 border-2 border-primary/30 border-t-primary rounded-full" />
                        ) : (
                          <Sparkles className="w-3 h-3" />
                        )}
                        AI Smart Draft
                      </button>
                    </div>
                    </div>
                    <p className="text-sm text-outline font-medium leading-relaxed">
                      Specific instructions for your hotel or restaurant (e.g., "Delivery through service entrance", "Contact Chef Musa on arrival").
                    </p>
                    <textarea 
                      value={config.requirements}
                      onChange={(e) => setConfig(prev => ({ ...prev, requirements: e.target.value }))}
                      className="w-full rounded-2xl border-2 border-gray-100 bg-gray-50 focus:border-primary/20 focus:bg-white outline-none transition-all p-6 font-medium text-body-md"
                      placeholder="Enter specific instructions here..."
                      rows={4}
                    />
                  </div>
                </div>

                <div className="lg:col-span-4 space-y-8">
                  {/* Dynamic Totals */}
                  <motion.div 
                    layout
                    className="bg-primary text-white rounded-[2.5rem] p-8 shadow-2xl flex flex-col justify-between min-h-[320px] relative overflow-hidden"
                  >
                    <div className="absolute top-0 right-0 w-32 h-32 bg-white/5 rounded-full -mr-16 -mt-16 blur-3xl" />
                    <div>
                      <h4 className="font-display font-bold text-2xl mb-1">Estimated Monthly Total</h4>
                      <p className="text-white/60 text-xs font-bold uppercase tracking-widest mb-8 italic">Based on 4 deliveries per month</p>
                      
                      <div className="flex items-baseline gap-2">
                        <span className="text-4xl font-black tracking-tighter">TZS 1,240,000</span>
                      </div>
                    </div>

                    <div className="pt-8 border-t border-white/10 space-y-4">
                      <div className="flex justify-between items-center text-sm font-semibold opacity-80">
                        <span>Product Value</span>
                        <span>TZS 1,180k</span>
                      </div>
                      <div className="flex justify-between items-center text-sm font-semibold opacity-80">
                        <span>Service Fee</span>
                        <span>TZS 60k</span>
                      </div>
                    </div>
                  </motion.div>

                  {/* Brand Visual */}
                  <div className="relative h-56 rounded-[2.5rem] overflow-hidden shadow-sm border border-gray-100">
                    <img 
                      src="https://lh3.googleusercontent.com/aida-public/AB6AXuDr-S_VPLuqv2i-4HJ8sulAkOn1v4XqZWde2hRyJjF9o32otdefRD3Vj8bblS4OUWQBOnW8vaoWAZjE9b1ps5q7jj-55NuCJKk3AdSRh5MmPzT9F_Q_dAAaXDvM5ADB4FRkuGB2T10IIVGUCLnZc11UEFtRwdDdepbhrvi42qZtdnkKNSurDmwMvc4sXsPkQyjiNm0K6Ohh0-EiznB5O5HJHx9966IBeiTyB3kC8rceBjxkYLnrLSK8Aga6jszKupqDqNDU9srDwkg" 
                      className="w-full h-full object-cover"
                      alt="Fresh Produce"
                      referrerPolicy="no-referrer"
                    />
                    <div className="absolute inset-0 bg-gradient-to-t from-black/80 via-transparent to-transparent flex items-end p-8">
                      <div className="bg-emerald-600 px-4 py-2 rounded-full flex items-center gap-2 shadow-lg">
                        <Leaf className="w-4 h-4 text-white" />
                        <span className="text-white text-[10px] font-black uppercase tracking-widest">Harvested Today</span>
                      </div>
                    </div>
                  </div>

                  {/* Finish Control */}
                  <button 
                    onClick={() => handleSaveContract()}
                    className="w-full bg-tertiary text-white py-6 px-10 rounded-2xl font-display font-black text-xl shadow-xl shadow-tertiary/20 hover:scale-[1.02] active:scale-[0.98] transition-all flex items-center justify-center gap-3 group"
                  >
                    Review Contract
                    <ArrowRight className="w-6 h-6 group-hover:translate-x-1 transition-transform" />
                  </button>
                </div>
              </div>
            </motion.div>
          )}
        </AnimatePresence>

        {/* Global Tracker Section */}
        {view === 'list' && (
          <section className="mt-12">
            <motion.div 
              initial={{ opacity: 0, y: 20 }}
              whileInView={{ opacity: 1, y: 0 }}
              viewport={{ once: true }}
              className="bg-white rounded-3xl p-6 shadow-lg border border-primary/5 relative overflow-hidden"
            >
              <div className="absolute top-0 right-0 w-32 h-32 bg-primary/5 rounded-full -mr-16 -mt-16 blur-3xl" />
              <div className="flex justify-between items-center mb-6">
                <h4 className="font-display font-bold text-xl text-primary">Platform Reach</h4>
                <span className="bg-tertiary/10 text-tertiary px-4 py-1 rounded-full text-xs font-bold uppercase tracking-widest flex items-center gap-2">
                  <span className="w-2 h-2 bg-tertiary rounded-full animate-pulse" />
                  Live Monitoring
                </span>
              </div>
              <div className="relative">
                <div className="h-4 w-full bg-surface-container rounded-full overflow-hidden mb-3">
                  <motion.div 
                    initial={{ width: 0 }}
                    whileInView={{ width: '75%' }}
                    transition={{ duration: 1.5, ease: 'easeOut' }}
                    className="h-full bg-gradient-to-r from-secondary to-primary-container rounded-full"
                  />
                </div>
                <div className="flex justify-between text-[10px] font-bold text-outline opacity-50 uppercase tracking-tighter">
                  <span>0% Utilized</span>
                  <span>100% Capacity</span>
                </div>
              </div>
              <p className="mt-4 text-body-md text-on-surface-variant leading-relaxed">
                You are currently at <span className="font-black text-primary text-lg">75% capacity</span> for bulk vegetable contracts this month.
              </p>
            </motion.div>
          </section>
        )}
      </main>

      {/* Bottom Navigation */}
      <nav className="fixed bottom-0 left-0 w-full z-50 bg-white/90 backdrop-blur-md border-t border-gray-100 px-4 py-3 pb-8 flex justify-around items-center shadow-[0_-8px_30px_rgb(0,0,0,0.04)] no-print">
        {[
          { id: 'dashboard', label: 'Dashboard', icon: <LayoutGrid className="w-5 h-5" />, roles: ['Admin', 'Buyer', 'Supplier'] },
          { id: 'market', label: 'Market', icon: <Store className="w-5 h-5" />, roles: ['Admin', 'Buyer'] },
          { id: 'contracts', label: 'Contracts', icon: <ClipboardList className="w-5 h-5" />, roles: ['Admin', 'Buyer', 'Supplier'] },
          { id: 'analytics', label: 'Analytics', icon: <BarChartIcon className="w-5 h-5" />, roles: ['Admin', 'Buyer'] },
          { id: 'admin', label: 'Admin', icon: <ShieldCheck className="w-5 h-5" />, roles: ['Admin'] },
          { id: 'profile', label: 'Profile', icon: <User className="w-5 h-5" />, roles: ['Admin', 'Buyer', 'Supplier'] }
        ].filter(item => item.roles.includes(userProfile?.role || 'Buyer')).map((item) => (
          <button
            key={item.id}
            onClick={() => {
              if (item.id === 'profile') setIsProfileOpen(true);
              else setActiveNav(item.id);
            }}
            className={`flex flex-col items-center gap-1.5 px-3 py-1.5 transition-all relative ${
              activeNav === item.id 
                ? 'text-primary' 
                : 'text-outline opacity-60'
            }`}
          >
            {activeNav === item.id && (
              <motion.div 
                layoutId="nav-pill"
                className="absolute -top-1 w-8 h-1 bg-primary rounded-full"
              />
            )}
            <div className={`p-1 rounded-xl transition-all ${
              activeNav === item.id ? 'bg-primary/5' : ''
            }`}>
              {item.icon}
            </div>
            <span className="font-display text-[10px] font-black uppercase tracking-widest leading-none">
              {item.label}
            </span>
          </button>
        ))}
      </nav>

      {/* Share Modal */}
      <AnimatePresence>
        {sharingContract && (
          <div className="fixed inset-0 z-[100] flex items-center justify-center p-4 no-print" id="share-modal">
            <motion.div 
              initial={{ opacity: 0 }}
              animate={{ opacity: 1 }}
              exit={{ opacity: 0 }}
              onClick={() => setSharingContract(null)}
              className="absolute inset-0 bg-on-surface/40 backdrop-blur-sm"
            />
            <motion.div 
              initial={{ opacity: 0, scale: 0.9, y: 20 }}
              animate={{ opacity: 1, scale: 1, y: 0 }}
              exit={{ opacity: 0, scale: 0.9, y: 20 }}
              className="relative w-full max-w-lg bg-white rounded-[2.5rem] shadow-2xl overflow-hidden"
            >
              <div className="px-8 py-6 bg-gray-50 border-b border-gray-100 flex justify-between items-center">
                <div>
                  <h2 className="font-display font-bold text-2xl text-primary">Share Contract</h2>
                  <p className="text-sm text-outline font-medium">Agreement ID: #{sharingContract.id}</p>
                </div>
                <button onClick={() => setSharingContract(null)} className="p-2 hover:bg-gray-200 rounded-full transition-colors" id="close-share">
                  <X className="w-6 h-6 text-outline" />
                </button>
              </div>

              <div className="p-8 space-y-6">
                <div className="bg-primary/5 p-6 rounded-2xl border border-primary/10">
                  <h3 className="font-display font-bold text-xl text-primary mb-1">{sharingContract.title}</h3>
                  <p className="text-sm text-on-surface-variant font-medium mb-4">{sharingContract.supplier}</p>
                  <div className="flex justify-between items-end border-t border-primary/10 pt-4">
                    <div>
                      <p className="text-[10px] font-black uppercase text-outline mb-1">Contract Value</p>
                      <p className="text-lg font-black text-primary">TSh {sharingContract.totalValue.toLocaleString()}</p>
                    </div>
                    <div className="text-right">
                      <p className="text-[10px] font-black uppercase text-outline mb-1">Status</p>
                      <span className={`px-3 py-0.5 rounded-full text-[10px] font-bold uppercase ${getStatusColor(sharingContract.status)}`}>
                        {sharingContract.status}
                      </span>
                    </div>
                  </div>
                </div>

                <div className="space-y-3">
                  <label className="text-[10px] font-black uppercase tracking-widest text-outline">Share Options</label>
                  <div className="grid grid-cols-2 gap-3">
                    <button 
                      onClick={copyToClipboard}
                      id="share-copy-link"
                      className="flex items-center justify-center gap-2 py-4 px-4 bg-white border-2 border-gray-100 rounded-2xl font-bold text-sm transition-all hover:border-primary/20 hover:bg-primary/5"
                    >
                      {copied ? <Check className="w-4 h-4 text-emerald-500" /> : <Link className="w-4 h-4" />}
                      {copied ? 'Copied!' : 'Copy Link'}
                    </button>
                    <button 
                      onClick={handlePrint}
                      id="share-print"
                      className="flex items-center justify-center gap-2 py-4 px-4 bg-white border-2 border-gray-100 rounded-2xl font-bold text-sm transition-all hover:border-primary/20 hover:bg-primary/5"
                    >
                      <Printer className="w-4 h-4" /> Print PDF
                    </button>
                  </div>
                    <button 
                      onClick={handleEmailShare}
                      id="share-email"
                      className="w-full flex items-center justify-center gap-2 py-4 bg-primary text-white rounded-2xl font-bold text-sm shadow-lg shadow-primary/20 hover:scale-[1.02] active:scale-[0.98] transition-all"
                    >
                      <Mail className="w-4 h-4" /> Email to Stakeholders
                    </button>
                </div>
              </div>
            </motion.div>
          </div>
        )}
      </AnimatePresence>

      {/* Print View Only (Hidden visually) */}
      {sharingContract && (
        <div className="print-only p-10 bg-white" id="print-view">
          <div className="flex justify-between items-start border-b-4 border-primary pb-8 mb-8">
            <div>
              <h1 className="font-display font-bold text-4xl text-primary mb-2 tracking-tighter">BULK SUPPLY AGREEMENT</h1>
              <p className="text-xl font-bold text-outline">Reference ID: #{sharingContract.id}</p>
            </div>
            <div className="text-right">
              <p className="font-black text-3xl text-primary leading-none mb-1">MAEL</p>
              <p className="text-[10px] font-black text-outline uppercase tracking-[0.2em]">Bulk Supply Ecosystem</p>
            </div>
          </div>

          <div className="grid grid-cols-2 gap-12 mb-12">
            <div>
              <h3 className="text-[10px] font-black uppercase text-outline border-b border-gray-200 pb-2 mb-4 tracking-widest">Supplier Identity</h3>
              <p className="text-2xl font-bold mb-1">{sharingContract.supplier}</p>
              <p className="text-on-surface-variant font-medium text-sm">Verified Platinum Supplier - {sharingContract.type} Category</p>
            </div>
            <div>
              <h3 className="text-[10px] font-black uppercase text-outline border-b border-gray-200 pb-2 mb-4 tracking-widest">Agreement Context</h3>
              <p className="text-2xl font-bold mb-1">{sharingContract.title}</p>
              <p className="text-on-surface-variant font-medium text-sm">Contract Lifecycle Status: {sharingContract.status}</p>
            </div>
          </div>

          <div className="bg-gray-50 p-10 rounded-[2rem] mb-12 border-2 border-gray-100 flex flex-col gap-8">
            <div className="grid grid-cols-2 gap-8 items-start">
              <div className="space-y-1">
                <p className="text-[10px] font-black uppercase text-outline tracking-wider">Total Agreement Value</p>
                <p className="text-4xl font-black text-primary tracking-tight">TSh {sharingContract.totalValue.toLocaleString()}</p>
              </div>
              <div className="flex justify-between">
                 <div className="space-y-1">
                  <p className="text-[10px] font-black uppercase text-outline tracking-wider">Commitment Volume</p>
                  <p className="text-xl font-bold text-on-surface">{sharingContract.amount.toLocaleString()} {sharingContract.unit}</p>
                </div>
                <div className="space-y-1 text-right">
                  <p className="text-[10px] font-black uppercase text-outline tracking-wider">Projected Progress</p>
                  <p className="text-xl font-bold text-primary">{sharingContract.progress}% Delivered</p>
                </div>
              </div>
            </div>
            
            <div className="grid grid-cols-2 gap-8 pt-6 border-t border-gray-200">
               <div className="space-y-1">
                <p className="text-[10px] font-black uppercase text-outline">Execution Start Date</p>
                <p className="font-bold">{sharingContract.startDate}</p>
              </div>
              <div className="space-y-1">
                <p className="text-[10px] font-black uppercase text-outline">Expected Fulfillment</p>
                <p className="font-bold">{sharingContract.endDate}</p>
              </div>
            </div>
          </div>

          <div className="grid grid-cols-2 gap-12 pt-16 mt-16 border-t border-gray-200">
            <div>
              <p className="text-[10px] font-black uppercase text-outline mb-12 tracking-widest">Authorized Signatory (Supplier)</p>
              <div className="h-px w-full bg-gray-400 mb-2 opacity-30" />
              <div className="flex justify-between text-[10px] font-bold text-outline">
                <span>Print Name: _______________________</span>
                <span>Date: ___ / ___ / 202_</span>
              </div>
            </div>
            <div>
              <p className="text-[10px] font-black uppercase text-outline mb-12 tracking-widest">Authorized Signatory (Receiver)</p>
              <div className="h-px w-full bg-gray-400 mb-2 opacity-30" />
              <div className="flex justify-between text-[10px] font-bold text-outline">
                <span>Print Name: _______________________</span>
                <span>Date: ___ / ___ / 202_</span>
              </div>
            </div>
          </div>

          <div className="mt-24 text-center pt-8 border-t border-gray-100">
            <p className="text-[9px] text-outline font-bold uppercase tracking-[0.3em] opacity-40">Generated by Mael supply management software • Valid digital certificate required for execution</p>
          </div>
        </div>
      )}

      {/* Notifications Drawer */}
      <AnimatePresence>
        {isNotificationsOpen && (
          <div className="fixed inset-0 z-[200] overflow-hidden">
            <motion.div 
              initial={{ opacity: 0 }}
              animate={{ opacity: 1 }}
              exit={{ opacity: 0 }}
              onClick={() => setIsNotificationsOpen(false)}
              className="absolute inset-0 bg-on-surface/40 backdrop-blur-sm"
            />
            <motion.div 
              initial={{ x: '100%' }}
              animate={{ x: 0 }}
              exit={{ x: '100%' }}
              transition={{ type: 'spring', damping: 25, stiffness: 200 }}
              className="absolute top-0 right-0 h-full w-full max-w-md bg-white shadow-2xl flex flex-col"
            >
              <div className="p-8 border-b border-gray-100 flex justify-between items-center">
                <h2 className="font-display font-bold text-2xl text-primary">Alert Center</h2>
                <button 
                  onClick={() => setIsNotificationsOpen(false)}
                  className="p-2 hover:bg-gray-100 rounded-xl transition-colors"
                >
                  <X className="w-6 h-6 text-outline" />
                </button>
              </div>
              <div className="flex-1 overflow-y-auto p-6 space-y-4">
                {notifications.map((n) => (
                  <div key={n.id} className="p-5 bg-gray-50 rounded-[1.5rem] border border-gray-100 hover:bg-primary/5 transition-colors cursor-pointer group">
                    <div className="flex justify-between items-start mb-2">
                      <h4 className="font-bold text-on-surface group-hover:text-primary transition-colors">{n.title}</h4>
                      <span className="text-[10px] font-bold text-outline uppercase">{n.time}</span>
                    </div>
                    <p className="text-sm text-on-surface-variant font-medium leading-relaxed">{n.body}</p>
                  </div>
                ))}
              </div>
            </motion.div>
          </div>
        )}
      </AnimatePresence>

      {/* Business Profile Modal */}
      <AnimatePresence>
        {isProfileOpen && (
          <div className="fixed inset-0 z-[200] flex items-center justify-center p-4">
            <motion.div 
              initial={{ opacity: 0 }}
              animate={{ opacity: 1 }}
              exit={{ opacity: 0 }}
              onClick={() => setIsProfileOpen(false)}
              className="absolute inset-0 bg-on-surface/60 backdrop-blur-md"
            />
            <motion.div 
              initial={{ opacity: 0, scale: 0.9 }}
              animate={{ opacity: 1, scale: 1 }}
              exit={{ opacity: 0, scale: 0.9 }}
              className="relative w-full max-w-xl bg-white rounded-[3rem] shadow-2xl overflow-hidden"
            >
              <div className="bg-primary p-12 text-center text-white relative">
                <button 
                  onClick={() => setIsProfileOpen(false)}
                  className="absolute top-6 right-6 p-2 bg-white/10 hover:bg-white/20 rounded-full transition-colors"
                >
                  <X className="w-6 h-6" />
                </button>
                <div className="w-24 h-24 rounded-full border-4 border-white/20 mx-auto mb-6 flex items-center justify-center overflow-hidden bg-white/10 p-2">
                   <div className="flex flex-col items-center leading-none">
                     <span className="font-display font-black text-2xl text-white">MAEL</span>
                     <span className="font-display font-black text-xs text-white/70">FOODS</span>
                   </div>
                </div>
                <h2 className="font-display font-black text-3xl tracking-tighter">MAEL Foods</h2>
                <p className="text-white/60 font-bold text-xs uppercase tracking-widest mt-2">{business.type} • {business.location}</p>
              </div>
              <div className="p-10 space-y-6">
                <div className="grid grid-cols-1 gap-4">
                  <div className="space-y-4 p-6 bg-gray-50 rounded-3xl border border-gray-100">
                    <p className="text-[10px] font-black uppercase text-outline tracking-widest">Active Role</p>
                    <div className="flex items-center gap-2">
                       <ShieldCheck className="w-5 h-5 text-primary" />
                       <p className="font-display font-bold text-xl">{userProfile?.role}</p>
                    </div>
                  </div>
                  <div className="space-y-4 p-6 bg-gray-50 rounded-3xl border border-gray-100">
                    <p className="text-[10px] font-black uppercase text-outline tracking-widest">Status</p>
                    <div className="flex items-center gap-2">
                       <CheckCircle2 className="w-5 h-5 text-emerald-600" />
                       <p className="font-display font-bold text-xl">Verified</p>
                    </div>
                  </div>
                </div>
                <button className="w-full py-4 bg-gray-100 text-outline font-bold rounded-2xl flex items-center justify-center gap-2 hover:bg-gray-200 transition-all">
                  <Edit2 className="w-4 h-4" /> Edit Business Profile
                </button>
                <button 
                  onClick={() => auth.signOut()}
                  className="w-full py-4 text-rose-600 font-bold flex items-center justify-center gap-2 hover:bg-rose-50 rounded-2xl transition-all"
                >
                  <LogOut className="w-4 h-4" /> Sign Out
                </button>
              </div>
            </motion.div>
          </div>
        )}
      </AnimatePresence>

      {/* Real-time Toast Notifications */}
      <AnimatePresence>
        {toast && (
          <motion.div
            key={toast.id}
            initial={{ opacity: 0, y: 100, x: '-50%' }}
            animate={{ opacity: 1, y: -20, x: '-50%' }}
            exit={{ opacity: 0, y: 100, x: '-50%' }}
            className="fixed bottom-24 left-1/2 z-[300] bg-primary text-white px-8 py-4 rounded-3xl shadow-2xl flex items-center gap-4 min-w-[300px] border border-white/20 backdrop-blur-xl"
          >
            <div className="p-2 bg-white/20 rounded-xl">
              <Bell className="w-5 h-5" />
            </div>
            <div>
              <p className="text-[10px] font-black uppercase tracking-widest opacity-60">System Update</p>
              <p className="font-bold text-sm">{toast.message}</p>
            </div>
            <button onClick={() => setToast(null)} className="ml-auto p-1 hover:bg-white/10 rounded-lg">
              <X className="w-4 h-4" />
            </button>
          </motion.div>
        )}
      </AnimatePresence>

      {/* Floating Feedback Button */}
      <button 
        onClick={() => setIsFeedbackOpen(true)}
        className="fixed bottom-32 right-8 z-[150] w-14 h-14 bg-secondary text-white rounded-2xl shadow-2xl flex items-center justify-center hover:scale-110 active:scale-90 transition-all no-print group"
      >
        <MessageSquare className="w-6 h-6 group-hover:rotate-12 transition-transform" />
      </button>

      {/* Feedback Modal */}
      <AnimatePresence>
        {isFeedbackOpen && (
          <div className="fixed inset-0 z-[400] flex items-center justify-center p-4">
            <motion.div 
              initial={{ opacity: 0 }}
              animate={{ opacity: 1 }}
              exit={{ opacity: 0 }}
              onClick={() => setIsFeedbackOpen(false)}
              className="absolute inset-0 bg-on-surface/60 backdrop-blur-md"
            />
            <motion.div 
              initial={{ opacity: 0, y: 50, scale: 0.9 }}
              animate={{ opacity: 1, y: 0, scale: 1 }}
              exit={{ opacity: 0, y: 50, scale: 0.9 }}
              className="relative w-full max-w-lg bg-white rounded-[2.5rem] shadow-2xl overflow-hidden"
            >
              <div className="p-8 bg-gray-50 border-b border-gray-100 flex justify-between items-center">
                <div>
                  <h2 className="font-display font-bold text-2xl text-primary">Give Feedback</h2>
                  <p className="text-sm text-outline font-medium">Help us improve the Bulk Supply ecosystem.</p>
                </div>
                <button onClick={() => setIsFeedbackOpen(false)} className="p-2 hover:bg-gray-200 rounded-xl transition-colors">
                  <X className="w-6 h-6 text-outline" />
                </button>
              </div>
              <div className="p-8 space-y-6">
                <div className="space-y-2">
                  <label className="text-[10px] font-black uppercase tracking-widest text-outline">Your Message</label>
                  <textarea 
                    value={feedbackText}
                    onChange={(e) => setFeedbackText(e.target.value)}
                    placeholder="Tell us what you like or report an issue..."
                    className="w-full h-40 bg-gray-50 border-2 border-gray-100 rounded-2xl p-4 font-medium focus:border-primary/20 focus:bg-white transition-all outline-none resize-none"
                  />
                </div>
                <button 
                  onClick={handleFeedbackSubmit}
                  disabled={isSubmittingFeedback || !feedbackText.trim()}
                  className="w-full py-4 bg-primary text-white rounded-2xl font-bold flex items-center justify-center gap-3 shadow-xl shadow-primary/20 hover:scale-[1.02] active:scale-[0.98] transition-all disabled:opacity-50 disabled:grayscale disabled:scale-100"
                >
                  {isSubmittingFeedback ? (
                    <motion.div 
                      animate={{ rotate: 360 }}
                      transition={{ repeat: Infinity, duration: 1, ease: 'linear' }}
                      className="w-5 h-5 border-2 border-white/30 border-t-white rounded-full"
                    />
                  ) : (
                    <Send className="w-5 h-5" />
                  )}
                  {isSubmittingFeedback ? 'Sending...' : 'Submit Feedback'}
                </button>
              </div>
            </motion.div>
          </div>
        )}
      </AnimatePresence>

      {/* AI Assistant Button & Side Panel */}
      <div className="fixed bottom-32 right-24 z-[200] flex flex-col items-end gap-4 no-print">
         <AnimatePresence>
           {isAiOpen && (
             <motion.div 
               initial={{ opacity: 0, scale: 0.9, y: 20, transformOrigin: 'bottom right' }}
               animate={{ opacity: 1, scale: 1, y: 0 }}
               exit={{ opacity: 0, scale: 0.9, y: 20 }}
               className="w-[380px] h-[550px] bg-white rounded-[2.5rem] shadow-[0_20px_50px_rgba(0,0,0,0.2)] border border-gray-100 flex flex-col overflow-hidden"
             >
               {/* AI Header */}
               <div className="p-6 bg-primary text-white flex justify-between items-center shrink-0">
                 <div className="flex items-center gap-3">
                   <div className="p-2 bg-white/20 rounded-xl">
                      <Bot className="w-6 h-6" />
                   </div>
                   <div>
                     <h3 className="font-display font-bold text-lg leading-tight">MAEL Assistant</h3>
                     <p className="text-[10px] font-bold uppercase tracking-widest opacity-60">AI Powered Procurement</p>
                   </div>
                 </div>
                 <button onClick={() => setIsAiOpen(false)} className="p-2 hover:bg-white/10 rounded-xl transition-colors">
                   <X className="w-5 h-5" />
                 </button>
               </div>

               {/* Chat Body */}
               <div className="flex-1 overflow-y-auto p-6 space-y-4 bg-gray-50/50">
                 {aiHistory.length === 0 && (
                   <div className="h-full flex flex-col items-center justify-center text-center p-6 space-y-4">
                      <div className="w-16 h-16 bg-primary/5 rounded-full flex items-center justify-center">
                        <Sparkles className="w-8 h-8 text-primary/30" />
                      </div>
                      <div>
                        <h4 className="font-bold text-lg text-on-surface">How can I help you today?</h4>
                        <p className="text-sm text-outline font-medium">Ask me about maize quality, contract templates, or logistics optimization.</p>
                      </div>
                      <div className="grid grid-cols-1 gap-2 w-full">
                        {['Draft rice agreement', 'Logistics hub status', 'Analyze supply risk'].map((hint) => (
                           <button 
                             key={hint}
                             onClick={() => { setAiInput(hint); }}
                             className="text-xs font-bold text-primary bg-white border border-gray-100 p-3 rounded-xl hover:border-primary/20 transition-all"
                           >
                             "{hint}"
                           </button>
                        ))}
                      </div>
                   </div>
                 )}
                 {aiHistory.map((chat, idx) => (
                   <div 
                     key={idx} 
                     className={`flex ${chat.role === 'user' ? 'justify-end' : 'justify-start'}`}
                   >
                     <div className={`max-w-[85%] p-4 rounded-2xl text-sm font-medium shadow-sm ${
                       chat.role === 'user' 
                         ? 'bg-primary text-white rounded-tr-none' 
                         : 'bg-white text-on-surface border border-gray-100 rounded-tl-none'
                     }`}>
                       {chat.parts[0].text}
                     </div>
                   </div>
                 ))}
                 {isAiThinking && (
                   <div className="flex justify-start">
                     <div className="bg-white p-4 rounded-2xl rounded-tl-none border border-gray-100 shadow-sm flex gap-1">
                       <span className="w-1.5 h-1.5 bg-primary/30 rounded-full animate-bounce [animation-delay:-0.3s]" />
                       <span className="w-1.5 h-1.5 bg-primary/30 rounded-full animate-bounce [animation-delay:-0.15s]" />
                       <span className="w-1.5 h-1.5 bg-primary/30 rounded-full animate-bounce" />
                     </div>
                   </div>
                 )}
               </div>

               {/* Chat Input */}
               <div className="p-4 bg-white border-t border-gray-100 shrink-0">
                 <div className="flex items-center gap-2 bg-gray-50 p-2 rounded-2xl border border-gray-100 focus-within:border-primary/20 transition-all">
                   <input 
                     type="text" 
                     value={aiInput}
                     onChange={(e) => setAiInput(e.target.value)}
                     onKeyPress={(e) => e.key === 'Enter' && handleAiChat()}
                     placeholder="Ask the assistant..."
                     className="flex-1 bg-transparent border-none outline-none p-2 text-sm font-medium"
                   />
                   <button 
                     onClick={handleAiChat}
                     disabled={!aiInput.trim() || isAiThinking}
                     className="w-10 h-10 bg-primary text-white rounded-xl flex items-center justify-center hover:scale-105 active:scale-95 disabled:opacity-50 transition-all shadow-lg shadow-primary/20"
                   >
                     <Send className="w-4 h-4" />
                   </button>
                 </div>
               </div>
             </motion.div>
           )}
         </AnimatePresence>

         <button 
           onClick={() => setIsAiOpen(!isAiOpen)}
           className={`w-14 h-14 rounded-2xl shadow-2xl flex items-center justify-center hover:scale-110 active:scale-90 transition-all group relative ${
             isAiOpen ? 'bg-primary text-white' : 'bg-white text-primary border border-gray-100'
           }`}
         >
           {isAiOpen ? <X className="w-6 h-6" /> : <Bot className="w-6 h-6 group-hover:rotate-12 transition-transform" />}
           <div className="absolute -top-1 -right-1 w-4 h-4 bg-tertiary rounded-full border-2 border-white animate-pulse" />
         </button>
      </div>
    </div>
  );
}
