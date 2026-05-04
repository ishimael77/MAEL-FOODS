import { GoogleGenAI } from "@google/genai";

const ai = new GoogleGenAI({ apiKey: process.env.GEMINI_API_KEY });

export const generateContractDetails = async (product: string, supplier: string, value: number) => {
  try {
    const response = await ai.models.generateContent({
      model: "gemini-3-flash-preview",
      contents: `Generate a professional short description (max 2 sentences) for a supply agreement for ${product} from ${supplier} with a total value of TSh ${value.toLocaleString()}. Focus on quality and reliability.`,
    });
    return response.text?.trim() || "Standard supply agreement for high-quality goods.";
  } catch (error) {
    console.error("Gemini Error:", error);
    return "Error generating AI description.";
  }
};

export const getLogisticsInsight = async (status: string, location: string) => {
  try {
    const response = await ai.models.generateContent({
      model: "gemini-3-flash-preview",
      contents: `Provide a very short (max 10 words) encouraging update for a logistics manager about a shipment that is '${status}' at '${location}'. Use a professional and optimistic tone.`,
    });
    return response.text?.trim() || "Shipment is progressing steadily towards the destination.";
  } catch (error) {
    console.error("Gemini Error:", error);
    return "Operations are proceeding as planned.";
  }
};

export const aiAssistantChat = async (history: { role: 'user' | 'model', parts: { text: string }[] }[], message: string) => {
  try {
    const chat = ai.chats.create({
      model: "gemini-3-flash-preview",
      config: {
        systemInstruction: "You are the MAEL Foods Procurement Assistant. You help logistics managers and buyers in Tanzania manage supply chains. You are professional, knowledgeable about local agriculture (maize, rice, produce), and helpful. Keep responses concise.",
      }
    });

    // Note: The SDK currently takes history in the create call or you can just use generateContent with history.
    // For simplicity and to stick to the skill's simple patterns:
    const contents = [
      ...history,
      { role: 'user', parts: [{ text: message }] }
    ];

    const response = await ai.models.generateContent({
      model: "gemini-3-flash-preview",
      contents: contents as any, // Simple casting for history pattern
    });

    return response.text?.trim() || "I'm sorry, I couldn't process that.";
  } catch (error) {
    console.error("Gemini Error:", error);
    return "My AI systems are momentarily offline. Please try again shortly.";
  }
};
